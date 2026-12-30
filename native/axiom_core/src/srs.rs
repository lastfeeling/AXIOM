//! Bit-exact `sing-box` binary `.srs` (v1..v4+) rule-set engine:
//! - LOUDS Succinct Trie `DomainMatcher` & `AdGuardMatcher` (`O(len)` match + full `Dump`)
//! - Sorted 128-bit `IpSet` (`O(log N)` IPv4/IPv6 containment + exact minimal CIDR decomposition)
//! - Full `DefaultHeadlessRule` & nested `LogicalHeadlessRule` (`and` / `or` / `invert`) evaluator
//! - Mtime-validated in-memory cache + sub-millisecond Rule-Set Inspector & search engine.

use std::collections::{BTreeSet, HashMap};
use std::fs;
use std::io::Read;
use std::net::{IpAddr, Ipv4Addr, Ipv6Addr};
use std::path::Path;
use std::sync::{Arc, OnceLock, RwLock};
use std::time::UNIX_EPOCH;

use flate2::read::ZlibDecoder;
use regex::{Regex, RegexBuilder};
use serde::{Deserialize, Serialize};

const SRS_MAGIC: [u8; 3] = [0x53, 0x52, 0x53]; // "SRS"
const MAX_RULE_SET_VERSION: u8 = 16;
const MAX_LOGICAL_DEPTH: usize = 100;

const PREFIX_LABEL: u8 = b'\r';
const ROOT_LABEL: u8 = b'\n';
const ANY_LABEL: u8 = b'*';
const SUFFIX_LABEL: u8 = b'\x08';

// Rule item tags from `SagerNet/sing-box/common/srs/binary.go`
const ITEM_QUERY_TYPE: u8 = 0;
const ITEM_NETWORK: u8 = 1;
const ITEM_DOMAIN: u8 = 2;
const ITEM_DOMAIN_KEYWORD: u8 = 3;
const ITEM_DOMAIN_REGEX: u8 = 4;
const ITEM_SOURCE_IP_CIDR: u8 = 5;
const ITEM_IP_CIDR: u8 = 6;
const ITEM_SOURCE_PORT: u8 = 7;
const ITEM_SOURCE_PORT_RANGE: u8 = 8;
const ITEM_PORT: u8 = 9;
const ITEM_PORT_RANGE: u8 = 10;
const ITEM_PROCESS_NAME: u8 = 11;
const ITEM_PROCESS_PATH: u8 = 12;
const ITEM_PACKAGE_NAME: u8 = 13;
const ITEM_WIFI_SSID: u8 = 14;
const ITEM_WIFI_BSSID: u8 = 15;
const ITEM_ADGUARD_DOMAIN: u8 = 16;
const ITEM_PROCESS_PATH_REGEX: u8 = 17;
const ITEM_NETWORK_TYPE: u8 = 18;
const ITEM_NETWORK_IS_EXPENSIVE: u8 = 19;
const ITEM_NETWORK_IS_CONSTRAINED: u8 = 20;
const ITEM_NETWORK_INTERFACE_ADDRESS: u8 = 21;
const ITEM_DEFAULT_INTERFACE_ADDRESS: u8 = 22;
const ITEM_PACKAGE_NAME_REGEX: u8 = 23;
const ITEM_FINAL: u8 = 0xFF;

struct SelectTables {
    mask: [u64; 65],
    select8: [u8; 256 * 8],
}

static TABLES: OnceLock<SelectTables> = OnceLock::new();

fn tables() -> &'static SelectTables {
    TABLES.get_or_init(|| {
        let mut mask = [0u64; 65];
        for i in 1..64 {
            mask[i] = (1u64 << i) - 1;
        }
        mask[64] = u64::MAX;

        let mut select8 = [8u8; 256 * 8];
        for i in 0..256usize {
            let mut w = i as u8;
            for j in 0..8usize {
                let tz = w.trailing_zeros() as u8; // 8 when w == 0
                select8[i * 8 + j] = tz;
                w &= w.wrapping_sub(1);
            }
        }
        SelectTables { mask, select8 }
    })
}

struct Cursor<'a> {
    data: &'a [u8],
    pos: usize,
}

impl<'a> Cursor<'a> {
    fn new(data: &'a [u8]) -> Self {
        Self { data, pos: 0 }
    }

    fn read_u8(&mut self) -> Result<u8, String> {
        if self.pos >= self.data.len() {
            return Err("unexpected EOF reading u8".to_string());
        }
        let b = self.data[self.pos];
        self.pos += 1;
        Ok(b)
    }

    fn read_bool(&mut self) -> Result<bool, String> {
        Ok(self.read_u8()? != 0)
    }

    fn read_exact(&mut self, len: usize) -> Result<&'a [u8], String> {
        let end = self
            .pos
            .checked_add(len)
            .ok_or_else(|| "length overflow".to_string())?;
        if end > self.data.len() {
            return Err("unexpected EOF reading slice".to_string());
        }
        let s = &self.data[self.pos..end];
        self.pos = end;
        Ok(s)
    }

    fn read_u64_be(&mut self) -> Result<u64, String> {
        let b = self.read_exact(8)?;
        Ok(u64::from_be_bytes([
            b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7],
        ]))
    }

    fn read_uvarint(&mut self) -> Result<u64, String> {
        let mut x: u64 = 0;
        let mut s: u32 = 0;
        for i in 0..10 {
            let b = self.read_u8()?;
            if b < 0x80 {
                if i == 9 && b > 1 {
                    return Err("uvarint overflow".to_string());
                }
                return Ok(x | ((b as u64) << s));
            }
            x |= ((b & 0x7F) as u64) << s;
            s += 7;
        }
        Err("uvarint too long".to_string())
    }

    fn read_slice_u8(&mut self) -> Result<Vec<u8>, String> {
        let len = self.read_uvarint()? as usize;
        Ok(self.read_exact(len)?.to_vec())
    }

    fn read_slice_u16_be(&mut self) -> Result<Vec<u16>, String> {
        let len = self.read_uvarint()? as usize;
        let raw = self.read_exact(len.saturating_mul(2))?;
        let mut out = Vec::with_capacity(len);
        for chunk in raw.chunks_exact(2) {
            out.push(u16::from_be_bytes([chunk[0], chunk[1]]));
        }
        Ok(out)
    }

    fn read_slice_u64_be(&mut self) -> Result<Vec<u64>, String> {
        let len = self.read_uvarint()? as usize;
        let raw = self.read_exact(len.saturating_mul(8))?;
        let mut out = Vec::with_capacity(len);
        for chunk in raw.chunks_exact(8) {
            out.push(u64::from_be_bytes([
                chunk[0], chunk[1], chunk[2], chunk[3], chunk[4], chunk[5], chunk[6], chunk[7],
            ]));
        }
        Ok(out)
    }

    fn read_string_list(&mut self) -> Result<Vec<String>, String> {
        let count = self.read_uvarint()? as usize;
        let mut out = Vec::with_capacity(count.min(4096));
        for _ in 0..count {
            let bytes = self.read_slice_u8()?;
            out.push(String::from_utf8_lossy(&bytes).into_owned());
        }
        Ok(out)
    }

    fn skip_prefix(&mut self) -> Result<(), String> {
        let addr_len = self.read_uvarint()? as usize;
        if addr_len != 4 && addr_len != 16 {
            return Err(format!("invalid prefix addr len {addr_len}"));
        }
        let _ = self.read_exact(addr_len)?;
        let _ = self.read_u8()?;
        Ok(())
    }
}

// ==================== Succinct LOUDS Set ====================

struct SuccinctSet {
    leaves: Vec<u64>,
    label_bitmap: Vec<u64>,
    labels: Vec<u8>,
    ranks: Vec<i32>,
    selects: Vec<i32>,
}

impl SuccinctSet {
    fn read(cur: &mut Cursor<'_>) -> Result<Self, String> {
        let _version = cur.read_u8()?;
        let mut leaves = cur.read_slice_u64_be()?;
        let label_bitmap = cur.read_slice_u64_be()?;
        let labels = cur.read_slice_u8()?;

        let (ones_count, zeros_count) = count_label_bitmap(&label_bitmap);
        if ones_count != zeros_count + 1 || labels.len() != zeros_count {
            return Err("malformed succinct set".to_string());
        }
        let needed_leaf_words = (ones_count + 63) >> 6;
        if leaves.len() < needed_leaf_words {
            leaves.resize(needed_leaf_words, 0);
        }

        let (selects, ranks) = index_select32_r64(&label_bitmap);
        Ok(Self {
            leaves,
            label_bitmap,
            labels,
            ranks,
            selects,
        })
    }

    #[inline]
    fn bitmap_bit(&self, i: usize) -> bool {
        let word_idx = i >> 6;
        if word_idx >= self.label_bitmap.len() {
            true
        } else {
            (self.label_bitmap[word_idx] & (1u64 << (i & 63))) != 0
        }
    }

    #[inline]
    fn leaf_bit(&self, i: usize) -> bool {
        let word_idx = i >> 6;
        if word_idx >= self.leaves.len() {
            false
        } else {
            (self.leaves[word_idx] & (1u64 << (i & 63))) != 0
        }
    }

    #[inline]
    fn count_zeros(&self, i: usize) -> usize {
        let word_i = i >> 6;
        let bit_j = i & 63;
        let base_ones = *self.ranks.get(word_i).unwrap_or(&0) as usize;
        let word = *self.label_bitmap.get(word_i).unwrap_or(&0);
        let ones = base_ones + (word & tables().mask[bit_j]).count_ones() as usize;
        i.saturating_sub(ones)
    }

    #[inline]
    fn select_ith_one(&self, i: usize) -> usize {
        if self.label_bitmap.is_empty() || self.selects.is_empty() {
            return 0;
        }
        let i32_target = i as i32;
        let mut word_i = (*self.selects.get(i >> 5).unwrap_or(&0) >> 6) as usize;
        while word_i + 1 < self.ranks.len() && self.ranks[word_i + 1] <= i32_target {
            word_i += 1;
        }
        let mut ww = *self.label_bitmap.get(word_i).unwrap_or(&0);
        let base = word_i << 6;
        let mut find_ith = (i32_target - *self.ranks.get(word_i).unwrap_or(&0)).max(0) as usize;
        let mut offset = 0usize;

        let ones32 = (ww as u32).count_ones() as usize;
        if ones32 <= find_ith {
            find_ith -= ones32;
            offset |= 32;
            ww >>= 32;
        }
        let ones16 = (ww as u16).count_ones() as usize;
        if ones16 <= find_ith {
            find_ith -= ones16;
            offset |= 16;
            ww >>= 16;
        }
        let ones8 = (ww as u8).count_ones() as usize;
        let tbl = &tables().select8;
        let pos_in_word = if ones8 <= find_ith {
            let idx = (((ww >> 5) as usize) & 0x7F8) | ((find_ith - ones8) & 7);
            (tbl.get(idx).copied().unwrap_or(8) as usize) + offset + 8
        } else {
            let idx = (((ww & 0xFF) as usize) << 3) | (find_ith & 7);
            (tbl.get(idx).copied().unwrap_or(8) as usize) + offset
        };
        base + pos_in_word
    }

    fn keys(&self) -> Vec<Vec<u8>> {
        let mut result = Vec::new();
        let mut current_key = Vec::<u8>::with_capacity(64);
        if self.leaf_bit(0) {
            result.push(Vec::new());
        }
        let mut stack: Vec<(usize, usize)> = vec![(0, 0)];
        while let Some(&mut (node_id, bm_idx)) = stack.last_mut() {
            if self.bitmap_bit(bm_idx) {
                stack.pop();
                if let Some(parent) = stack.last_mut() {
                    current_key.pop();
                    parent.1 += 1;
                }
                continue;
            }
            let label_idx = bm_idx.saturating_sub(node_id);
            let Some(&ch) = self.labels.get(label_idx) else {
                break;
            };
            current_key.push(ch);
            let next_node_id = self.count_zeros(bm_idx + 1);
            let next_bm_idx = self.select_ith_one(next_node_id.saturating_sub(1)) + 1;
            if self.leaf_bit(next_node_id) {
                result.push(current_key.clone());
            }
            stack.push((next_node_id, next_bm_idx));
        }
        result
    }
}

fn count_label_bitmap(bm: &[u64]) -> (usize, usize) {
    let mut ones = 0usize;
    let mut last_one: isize = -1;
    for (idx, &w) in bm.iter().enumerate() {
        ones += w.count_ones() as usize;
        if w != 0 {
            last_one = ((idx << 6) | (63 - w.leading_zeros() as usize)) as isize;
        }
    }
    let zeros = ((last_one + 1) - (ones as isize)).max(0) as usize;
    (ones, zeros)
}

fn index_select32_r64(words: &[u64]) -> (Vec<i32>, Vec<i32>) {
    let total_bits = words.len() << 6;
    let mut sidx = Vec::with_capacity(words.len());
    let mut ith: i32 = -1;
    for i in 0..total_bits {
        if (words[i >> 6] & (1u64 << (i & 63))) != 0 {
            ith += 1;
            if (ith & 31) == 0 {
                sidx.push(i as i32);
            }
        }
    }
    let mut ridx = Vec::with_capacity(words.len() + 1);
    let mut acc: i32 = 0;
    for &w in words {
        ridx.push(acc);
        acc += w.count_ones() as i32;
    }
    ridx.push(acc);
    (sidx, ridx)
}

fn reverse_domain(s: &str) -> String {
    s.chars().rev().collect()
}

fn reverse_key_bytes(raw: &[u8]) -> String {
    match std::str::from_utf8(raw) {
        Ok(s) => reverse_domain(s),
        Err(_) => String::from_utf8_lossy(&raw.iter().copied().rev().collect::<Vec<u8>>()).into_owned(),
    }
}

struct DomainMatcher {
    set: SuccinctSet,
}

impl DomainMatcher {
    fn read(cur: &mut Cursor<'_>) -> Result<Self, String> {
        Ok(Self {
            set: SuccinctSet::read(cur)?,
        })
    }

    fn matches(&self, domain: &str) -> bool {
        let rev = reverse_domain(domain);
        let key = rev.as_bytes();
        let mut node_id = 0usize;
        let mut bm_idx = 0usize;

        for &current_char in key {
            loop {
                if self.set.bitmap_bit(bm_idx) {
                    return false;
                }
                let Some(&next_label) = self.set.labels.get(bm_idx.saturating_sub(node_id)) else {
                    return false;
                };
                if next_label == PREFIX_LABEL {
                    return true;
                }
                if next_label == ROOT_LABEL {
                    let next_node_id = self.set.count_zeros(bm_idx + 1);
                    if current_char == b'.' && self.set.leaf_bit(next_node_id) {
                        return true;
                    }
                }
                if next_label == current_char {
                    break;
                }
                bm_idx += 1;
            }
            node_id = self.set.count_zeros(bm_idx + 1);
            bm_idx = self.set.select_ith_one(node_id.saturating_sub(1)) + 1;
        }

        if self.set.leaf_bit(node_id) {
            return true;
        }
        loop {
            if self.set.bitmap_bit(bm_idx) {
                return false;
            }
            let Some(&next_label) = self.set.labels.get(bm_idx.saturating_sub(node_id)) else {
                return false;
            };
            if next_label == PREFIX_LABEL || next_label == ROOT_LABEL {
                return true;
            }
            bm_idx += 1;
        }
    }

    fn dump(&self) -> (Vec<String>, Vec<String>) {
        let mut domain_set = BTreeSet::new();
        let mut prefix_map = BTreeSet::new();
        let mut suffix_list = BTreeSet::new();

        for raw_key in self.set.keys() {
            if raw_key.is_empty() {
                continue;
            }
            let key = reverse_key_bytes(&raw_key);
            let bytes = key.as_bytes();
            match bytes.first().copied() {
                Some(PREFIX_LABEL) => {
                    if let Some(rest) = key.get(1..) {
                        prefix_map.insert(rest.to_string());
                    }
                }
                Some(ROOT_LABEL) => {
                    if let Some(rest) = key.get(1..) {
                        suffix_list.insert(rest.to_string());
                    }
                }
                Some(_) => {
                    domain_set.insert(key);
                }
                None => {}
            }
        }

        for raw_prefix in prefix_map {
            if let Some(root_domain) = raw_prefix.strip_prefix('.') {
                if domain_set.remove(root_domain) {
                    suffix_list.insert(root_domain.to_string());
                    continue;
                }
            }
            suffix_list.insert(raw_prefix);
        }

        (
            domain_set.into_iter().collect(),
            suffix_list.into_iter().collect(),
        )
    }
}

struct AdGuardMatcher {
    set: SuccinctSet,
}

impl AdGuardMatcher {
    fn read(cur: &mut Cursor<'_>) -> Result<Self, String> {
        Ok(Self {
            set: SuccinctSet::read(cur)?,
        })
    }

    fn matches(&self, domain: &str) -> bool {
        let rev = reverse_domain(domain);
        let mut slice = rev.as_bytes();
        if self.has_with_depth(slice, 0, 0, 0) {
            return true;
        }
        loop {
            let mut prefixed = Vec::with_capacity(slice.len() + 1);
            prefixed.push(SUFFIX_LABEL);
            prefixed.extend_from_slice(slice);
            if self.has_with_depth(&prefixed, 0, 0, 0) {
                return true;
            }
            match slice.iter().position(|&b| b == b'.') {
                Some(idx) => slice = &slice[idx + 1..],
                None => return false,
            }
        }
    }

    fn has_with_depth(&self, key: &[u8], mut node_id: usize, mut bm_idx: usize, depth: usize) -> bool {
        if depth > 100 {
            return false;
        }
        for (i, &current_char) in key.iter().enumerate() {
            loop {
                if self.set.bitmap_bit(bm_idx) {
                    return false;
                }
                let Some(&next_label) = self.set.labels.get(bm_idx.saturating_sub(node_id)) else {
                    return false;
                };
                if next_label == PREFIX_LABEL {
                    return true;
                }
                if next_label == ROOT_LABEL {
                    let next_node_id = self.set.count_zeros(bm_idx + 1);
                    if current_char == b'.' && self.set.leaf_bit(next_node_id) {
                        return true;
                    }
                }
                if next_label == current_char {
                    break;
                }
                if next_label == ANY_LABEL || next_label == SUFFIX_LABEL {
                    let next_node_id = self.set.count_zeros(bm_idx + 1);
                    let next_bm_idx = self.set.select_ith_one(next_node_id.saturating_sub(1)) + 1;
                    if self.has_with_depth(&key[i..], next_node_id, next_bm_idx, depth + 1) {
                        return true;
                    }
                    for j in (i + 1)..=key.len() {
                        if self.has_with_depth(&key[j..], next_node_id, next_bm_idx, depth + 1) {
                            return true;
                        }
                    }
                }
                bm_idx += 1;
            }
            node_id = self.set.count_zeros(bm_idx + 1);
            bm_idx = self.set.select_ith_one(node_id.saturating_sub(1)) + 1;
        }

        if self.set.leaf_bit(node_id) {
            return true;
        }
        loop {
            if self.set.bitmap_bit(bm_idx) {
                return false;
            }
            let Some(&next_label) = self.set.labels.get(bm_idx.saturating_sub(node_id)) else {
                return false;
            };
            if next_label == PREFIX_LABEL || next_label == ROOT_LABEL || next_label == SUFFIX_LABEL
            {
                return true;
            }
            if next_label == ANY_LABEL {
                let next_node_id = self.set.count_zeros(bm_idx + 1);
                let next_bm_idx = self.set.select_ith_one(next_node_id.saturating_sub(1)) + 1;
                return self.has_with_depth(&[], next_node_id, next_bm_idx, depth + 1);
            }
            bm_idx += 1;
        }
    }

    fn dump(&self) -> Vec<String> {
        let mut out = Vec::new();
        for raw_key in self.set.keys() {
            if raw_key.is_empty() {
                continue;
            }
            let key = reverse_key_bytes(&raw_key);
            let bytes = key.as_bytes();
            let mut is_suffix = false;
            let mut has_start = false;
            let mut start_idx = 0usize;
            match bytes[0] {
                PREFIX_LABEL => start_idx = 1,
                ROOT_LABEL => {
                    start_idx = 1;
                    is_suffix = true;
                }
                _ => has_start = true,
            }
            let (end_idx, has_end) = if bytes.last() == Some(&SUFFIX_LABEL) && bytes.len() > start_idx {
                (bytes.len() - 1, false)
            } else {
                (bytes.len(), true)
            };
            let core = key.get(start_idx..end_idx).unwrap_or_default();
            let mut formatted = String::with_capacity(core.len() + 3);
            if is_suffix {
                formatted.push_str("||");
            } else if has_start {
                formatted.push('|');
            }
            formatted.push_str(core);
            if has_end {
                formatted.push('^');
            }
            out.push(formatted);
        }
        out
    }
}

// ==================== Sorted IPSet (IPv4 + IPv6) ====================

struct IpSet {
    v4_ranges: Vec<(u32, u32)>,
    v6_ranges: Vec<(u128, u128)>,
}

impl IpSet {
    fn read(cur: &mut Cursor<'_>) -> Result<Self, String> {
        let version = cur.read_u8()?;
        if version != 1 {
            return Err(format!("unsupported ipset version {version}"));
        }
        let count = cur.read_u64_be()? as usize;
        let mut v4_ranges = Vec::new();
        let mut v6_ranges = Vec::new();

        for _ in 0..count {
            let from = read_ip_addr(cur)?;
            let to = read_ip_addr(cur)?;
            match (from, to) {
                (IpAddr::V4(f), IpAddr::V4(t)) => {
                    v4_ranges.push((u32::from(f), u32::from(t)));
                }
                (IpAddr::V6(f), IpAddr::V6(t)) => {
                    v6_ranges.push((u128::from(f), u128::from(t)));
                }
                _ => return Err("mismatched ip family in ipset range".to_string()),
            }
        }
        v4_ranges.sort_unstable_by_key(|r| r.0);
        v6_ranges.sort_unstable_by_key(|r| r.0);
        Ok(Self {
            v4_ranges,
            v6_ranges,
        })
    }

    fn contains(&self, addr: IpAddr) -> bool {
        match addr {
            IpAddr::V4(v4) => {
                let target = u32::from(v4);
                let idx = self.v4_ranges.partition_point(|&(start, _)| start <= target);
                idx > 0 && target <= self.v4_ranges[idx - 1].1
            }
            IpAddr::V6(v6) => {
                let target = u128::from(v6);
                let idx = self.v6_ranges.partition_point(|&(start, _)| start <= target);
                idx > 0 && target <= self.v6_ranges[idx - 1].1
            }
        }
    }

    fn dump_cidrs(&self) -> Vec<String> {
        let mut out = Vec::with_capacity(self.v4_ranges.len() + self.v6_ranges.len());
        for &(start, end) in &self.v4_ranges {
            decompose_v4_range(start, end, &mut out);
        }
        for &(start, end) in &self.v6_ranges {
            decompose_v6_range(start, end, &mut out);
        }
        out
    }
}

fn read_ip_addr(cur: &mut Cursor<'_>) -> Result<IpAddr, String> {
    let len = cur.read_uvarint()? as usize;
    match len {
        4 => {
            let b = cur.read_exact(4)?;
            Ok(IpAddr::V4(Ipv4Addr::new(b[0], b[1], b[2], b[3])))
        }
        16 => {
            let b = cur.read_exact(16)?;
            let mut arr = [0u8; 16];
            arr.copy_from_slice(b);
            Ok(IpAddr::V6(Ipv6Addr::from(arr)))
        }
        _ => Err(format!("invalid ip addr byte len {len}")),
    }
}

fn decompose_v4_range(start: u32, end: u32, out: &mut Vec<String>) {
    if start > end {
        return;
    }
    if start == 0 && end == u32::MAX {
        out.push("0.0.0.0/0".to_string());
        return;
    }
    let mut cur = start;
    loop {
        let tz = if cur == 0 { 32 } else { cur.trailing_zeros() };
        let span = (end - cur) as u64 + 1;
        let k_rem = 63 - span.leading_zeros();
        let k = tz.min(k_rem);
        let prefix = 32 - k;
        out.push(format!("{}/{prefix}", Ipv4Addr::from(cur)));
        let block_last = if k == 32 {
            u32::MAX
        } else {
            cur + ((1u32 << k) - 1)
        };
        if block_last >= end {
            break;
        }
        cur = block_last + 1;
    }
}

fn decompose_v6_range(start: u128, end: u128, out: &mut Vec<String>) {
    if start > end {
        return;
    }
    if start == 0 && end == u128::MAX {
        out.push("::/0".to_string());
        return;
    }
    let mut cur = start;
    loop {
        let tz = if cur == 0 { 128 } else { cur.trailing_zeros() };
        let span = (end - cur) + 1; // Safe since !(start == 0 && end == u128::MAX)
        let k_rem = 127 - span.leading_zeros();
        let k = tz.min(k_rem);
        let prefix = 128 - k;
        out.push(format!("{}/{prefix}", Ipv6Addr::from(cur)));
        let block_last = if k == 128 {
            u128::MAX
        } else {
            cur + ((1u128 << k) - 1)
        };
        if block_last >= end {
            break;
        }
        cur = block_last + 1;
    }
}

// ==================== Headless Rule AST & Evaluator ====================

pub struct MatchContext<'a> {
    pub domain: Option<&'a str>,
    pub ip: Option<IpAddr>,
    pub port: Option<u16>,
    pub network: Option<&'a str>,
    pub process_name: Option<&'a str>,
    pub package_name: Option<&'a str>,
}

enum CompiledRule {
    Default(DefaultRule),
    Logical(LogicalRule),
}

struct LogicalRule {
    is_and: bool,
    rules: Vec<CompiledRule>,
    invert: bool,
}

#[derive(Default)]
struct DefaultRule {
    networks: Vec<String>,
    domain_matcher: Option<DomainMatcher>,
    domain_keywords: Vec<String>,
    domain_regex_raw: Vec<String>,
    domain_regexes: Vec<Regex>,
    adguard_matcher: Option<AdGuardMatcher>,
    ip_set: Option<IpSet>,
    source_ip_set: Option<IpSet>,
    ports: Vec<u16>,
    port_ranges: Vec<(u16, u16)>,
    process_names: Vec<String>,
    process_paths: Vec<String>,
    process_path_regex_raw: Vec<String>,
    process_path_regexes: Vec<Regex>,
    package_names: Vec<String>,
    package_name_regex_raw: Vec<String>,
    package_name_regexes: Vec<Regex>,
    has_other_unmatched_condition: bool,
    invert: bool,
}

fn compile_regex_list(patterns: &[String]) -> Vec<Regex> {
    patterns
        .iter()
        .filter_map(|p| {
            RegexBuilder::new(p)
                .size_limit(4 * 1024 * 1024)
                .dfa_size_limit(4 * 1024 * 1024)
                .build()
                .ok()
        })
        .collect()
}

fn parse_port_range_spec(spec: &str) -> Option<(u16, u16)> {
    let (a, b) = spec.split_once(':')?;
    let lo = if a.trim().is_empty() {
        1
    } else {
        a.trim().parse::<u16>().ok()?
    };
    let hi = if b.trim().is_empty() {
        65535
    } else {
        b.trim().parse::<u16>().ok()?
    };
    Some((lo.min(hi), lo.max(hi)))
}

impl CompiledRule {
    fn read(cur: &mut Cursor<'_>, depth: usize) -> Result<Self, String> {
        if depth > MAX_LOGICAL_DEPTH {
            return Err("logical rule nested too deep".to_string());
        }
        let rule_type = cur.read_u8()?;
        match rule_type {
            0 => Ok(Self::Default(DefaultRule::read(cur)?)),
            1 => {
                let mode = cur.read_u8()?;
                let is_and = match mode {
                    0 => true,
                    1 => false,
                    _ => return Err(format!("unknown logical mode {mode}")),
                };
                let count = cur.read_uvarint()? as usize;
                let mut rules = Vec::with_capacity(count.min(256));
                for _ in 0..count {
                    rules.push(Self::read(cur, depth + 1)?);
                }
                let invert = cur.read_bool()?;
                Ok(Self::Logical(LogicalRule {
                    is_and,
                    rules,
                    invert,
                }))
            }
            _ => Err(format!("unknown rule type {rule_type}")),
        }
    }

    fn matches(&self, ctx: &MatchContext<'_>) -> bool {
        match self {
            Self::Default(d) => d.matches(ctx),
            Self::Logical(l) => {
                let raw = if l.is_and {
                    l.rules.iter().all(|r| r.matches(ctx))
                } else {
                    l.rules.iter().any(|r| r.matches(ctx))
                };
                if l.invert {
                    !raw
                } else {
                    raw
                }
            }
        }
    }
}

impl DefaultRule {
    fn read(cur: &mut Cursor<'_>) -> Result<Self, String> {
        let mut r = Self::default();
        loop {
            let item = cur.read_u8()?;
            match item {
                ITEM_QUERY_TYPE => {
                    let _ = cur.read_slice_u16_be()?;
                    r.has_other_unmatched_condition = true;
                }
                ITEM_NETWORK => {
                    r.networks = cur
                        .read_string_list()?
                        .into_iter()
                        .map(|s| s.to_ascii_lowercase())
                        .collect();
                }
                ITEM_DOMAIN => {
                    r.domain_matcher = Some(DomainMatcher::read(cur)?);
                }
                ITEM_DOMAIN_KEYWORD => {
                    r.domain_keywords = cur
                        .read_string_list()?
                        .into_iter()
                        .map(|s| s.to_ascii_lowercase())
                        .collect();
                }
                ITEM_DOMAIN_REGEX => {
                    r.domain_regex_raw = cur.read_string_list()?;
                    r.domain_regexes = compile_regex_list(&r.domain_regex_raw);
                }
                ITEM_SOURCE_IP_CIDR => {
                    r.source_ip_set = Some(IpSet::read(cur)?);
                }
                ITEM_IP_CIDR => {
                    r.ip_set = Some(IpSet::read(cur)?);
                }
                ITEM_SOURCE_PORT => {
                    let _ = cur.read_slice_u16_be()?;
                    r.has_other_unmatched_condition = true;
                }
                ITEM_SOURCE_PORT_RANGE => {
                    let _ = cur.read_string_list()?;
                    r.has_other_unmatched_condition = true;
                }
                ITEM_PORT => {
                    r.ports = cur.read_slice_u16_be()?;
                }
                ITEM_PORT_RANGE => {
                    let specs = cur.read_string_list()?;
                    r.port_ranges = specs.iter().filter_map(|s| parse_port_range_spec(s)).collect();
                }
                ITEM_PROCESS_NAME => {
                    r.process_names = cur
                        .read_string_list()?
                        .into_iter()
                        .map(|s| s.to_ascii_lowercase())
                        .collect();
                }
                ITEM_PROCESS_PATH => {
                    r.process_paths = cur
                        .read_string_list()?
                        .into_iter()
                        .map(|s| s.to_ascii_lowercase())
                        .collect();
                }
                ITEM_PROCESS_PATH_REGEX => {
                    r.process_path_regex_raw = cur.read_string_list()?;
                    r.process_path_regexes = compile_regex_list(&r.process_path_regex_raw);
                }
                ITEM_PACKAGE_NAME => {
                    r.package_names = cur
                        .read_string_list()?
                        .into_iter()
                        .map(|s| s.to_ascii_lowercase())
                        .collect();
                }
                ITEM_PACKAGE_NAME_REGEX => {
                    r.package_name_regex_raw = cur.read_string_list()?;
                    r.package_name_regexes = compile_regex_list(&r.package_name_regex_raw);
                }
                ITEM_WIFI_SSID | ITEM_WIFI_BSSID => {
                    let _ = cur.read_string_list()?;
                    r.has_other_unmatched_condition = true;
                }
                ITEM_ADGUARD_DOMAIN => {
                    r.adguard_matcher = Some(AdGuardMatcher::read(cur)?);
                }
                ITEM_NETWORK_TYPE => {
                    let _ = cur.read_slice_u8()?;
                    r.has_other_unmatched_condition = true;
                }
                ITEM_NETWORK_IS_EXPENSIVE | ITEM_NETWORK_IS_CONSTRAINED => {
                    r.has_other_unmatched_condition = true;
                }
                ITEM_NETWORK_INTERFACE_ADDRESS => {
                    let map_len = cur.read_uvarint()? as usize;
                    for _ in 0..map_len {
                        let _key = cur.read_u8()?;
                        let p_count = cur.read_uvarint()? as usize;
                        for _ in 0..p_count {
                            cur.skip_prefix()?;
                        }
                    }
                    r.has_other_unmatched_condition = true;
                }
                ITEM_DEFAULT_INTERFACE_ADDRESS => {
                    let p_count = cur.read_uvarint()? as usize;
                    for _ in 0..p_count {
                        cur.skip_prefix()?;
                    }
                    r.has_other_unmatched_condition = true;
                }
                ITEM_FINAL => {
                    r.invert = cur.read_bool()?;
                    return Ok(r);
                }
                other => {
                    return Err(format!("unknown srs rule item type {other}"));
                }
            }
        }
    }

    fn matches(&self, ctx: &MatchContext<'_>) -> bool {
        let raw = self.matches_uninverted(ctx);
        if self.invert {
            !raw
        } else {
            raw
        }
    }

    fn matches_uninverted(&self, ctx: &MatchContext<'_>) -> bool {
        if self.has_other_unmatched_condition || self.source_ip_set.is_some() {
            return false;
        }

        // 1. Network group (if present)
        if !self.networks.is_empty() {
            let Some(net) = ctx.network else {
                return false;
            };
            let net_low = net.to_ascii_lowercase();
            if !self.networks.iter().any(|n| n == &net_low) {
                return false;
            }
        }

        // 2. Destination Address + Destination IP CIDR group (ORed together in sing-box `abstractDefaultRule`)
        let has_dest_addr = self.domain_matcher.is_some()
            || !self.domain_keywords.is_empty()
            || !self.domain_regexes.is_empty()
            || self.adguard_matcher.is_some()
            || self.ip_set.is_some();

        if has_dest_addr {
            let mut dest_matched = false;
            if let Some(dom) = ctx.domain {
                let dom_low = dom.trim().trim_end_matches('.').to_ascii_lowercase();
                if !dom_low.is_empty() {
                    if let Some(ref m) = self.domain_matcher {
                        if m.matches(&dom_low) {
                            dest_matched = true;
                        }
                    }
                    if !dest_matched
                        && self
                            .domain_keywords
                            .iter()
                            .any(|kw| !kw.is_empty() && dom_low.contains(kw))
                    {
                        dest_matched = true;
                    }
                    if !dest_matched && self.domain_regexes.iter().any(|re| re.is_match(&dom_low)) {
                        dest_matched = true;
                    }
                    if !dest_matched {
                        if let Some(ref ag) = self.adguard_matcher {
                            if ag.matches(&dom_low) {
                                dest_matched = true;
                            }
                        }
                    }
                }
            }
            if !dest_matched {
                if let (Some(ip), Some(ref ip_set)) = (ctx.ip, &self.ip_set) {
                    if ip_set.contains(ip) {
                        dest_matched = true;
                    }
                }
            }
            if !dest_matched {
                return false;
            }
        }

        // 3. Destination Port group (`Port` OR `PortRange`)
        if !self.ports.is_empty() || !self.port_ranges.is_empty() {
            let Some(p) = ctx.port else {
                return false;
            };
            let port_ok = self.ports.contains(&p)
                || self
                    .port_ranges
                    .iter()
                    .any(|&(lo, hi)| p >= lo && p <= hi);
            if !port_ok {
                return false;
            }
        }

        // 4. Process Name / Process Path group
        let has_proc = !self.process_names.is_empty()
            || !self.process_paths.is_empty()
            || !self.process_path_regexes.is_empty();
        if has_proc {
            let Some(proc_in) = ctx.process_name else {
                return false;
            };
            let low = proc_in.to_ascii_lowercase();
            let base = Path::new(&low)
                .file_name()
                .map(|s| s.to_string_lossy().into_owned())
                .unwrap_or_else(|| low.clone());
            let proc_ok = self.process_names.iter().any(|p| p == &base || p == &low)
                || self.process_paths.iter().any(|p| p == &low)
                || self.process_path_regexes.iter().any(|re| re.is_match(proc_in));
            if !proc_ok {
                return false;
            }
        }

        // 5. Android Package Name group
        let has_pkg = !self.package_names.is_empty() || !self.package_name_regexes.is_empty();
        if has_pkg {
            let Some(pkg_in) = ctx.package_name else {
                return false;
            };
            let low = pkg_in.to_ascii_lowercase();
            let pkg_ok = self.package_names.iter().any(|p| p == &low)
                || self.package_name_regexes.iter().any(|re| re.is_match(&low));
            if !pkg_ok {
                return false;
            }
        }

        true
    }
}

// ==================== Compiled Rule-Set & Inspector Catalog ====================

#[derive(Debug, Clone, Serialize)]
pub struct InspectedRuleEntry {
    #[serde(rename = "type")]
    pub rule_type: &'static str,
    pub value: String,
}

#[derive(Debug, Clone, Default, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RuleSetCounts {
    pub domain_suffix: usize,
    pub domain: usize,
    pub domain_keyword: usize,
    pub domain_regex: usize,
    pub adguard: usize,
    pub ip_cidr: usize,
    pub process: usize,
    pub total: usize,
}

struct InspectedCatalog {
    counts: RuleSetCounts,
    entries: Vec<InspectedRuleEntry>,
}

pub struct CompiledRuleSet {
    pub version: u8,
    pub file_size: u64,
    rules: Vec<CompiledRule>,
    catalog: OnceLock<InspectedCatalog>,
}

impl CompiledRuleSet {
    pub fn from_bytes(bytes: &[u8]) -> Result<Self, String> {
        if bytes.len() < 8 || bytes[0..3] != SRS_MAGIC {
            return Err("invalid .srs magic header".to_string());
        }
        let version = bytes[3];
        if version == 0 || version > MAX_RULE_SET_VERSION {
            return Err(format!("unsupported .srs version {version}"));
        }
        let mut decoder = ZlibDecoder::new(&bytes[4..]);
        let mut decompressed = Vec::with_capacity(bytes.len().saturating_mul(2));
        decoder
            .read_to_end(&mut decompressed)
            .map_err(|e| format!("zlib decode failed: {e}"))?;

        let mut cur = Cursor::new(&decompressed);
        let rule_count = cur.read_uvarint()? as usize;
        let mut rules = Vec::with_capacity(rule_count.min(256));
        for _ in 0..rule_count {
            rules.push(CompiledRule::read(&mut cur, 0)?);
        }

        Ok(Self {
            version,
            file_size: bytes.len() as u64,
            rules,
            catalog: OnceLock::new(),
        })
    }

    pub fn rule_count(&self) -> usize {
        self.rules.len()
    }

    pub fn matches(&self, ctx: &MatchContext<'_>) -> bool {
        self.rules.iter().any(|r| r.matches(ctx))
    }

    fn build_catalog(&self) -> InspectedCatalog {
        let mut counts = RuleSetCounts::default();
        let mut entries = Vec::new();

        fn collect_rule(
            rule: &CompiledRule,
            counts: &mut RuleSetCounts,
            entries: &mut Vec<InspectedRuleEntry>,
        ) {
            match rule {
                CompiledRule::Logical(l) => {
                    for sub in &l.rules {
                        collect_rule(sub, counts, entries);
                    }
                }
                CompiledRule::Default(d) => {
                    if let Some(ref dm) = d.domain_matcher {
                        let (exact_domains, suffixes) = dm.dump();
                        counts.domain_suffix += suffixes.len();
                        for s in suffixes {
                            entries.push(InspectedRuleEntry {
                                rule_type: "DOMAIN-SUFFIX",
                                value: s,
                            });
                        }
                        counts.domain += exact_domains.len();
                        for dom in exact_domains {
                            entries.push(InspectedRuleEntry {
                                rule_type: "DOMAIN",
                                value: dom,
                            });
                        }
                    }
                    counts.domain_keyword += d.domain_keywords.len();
                    for kw in &d.domain_keywords {
                        entries.push(InspectedRuleEntry {
                            rule_type: "DOMAIN-KEYWORD",
                            value: kw.clone(),
                        });
                    }
                    counts.domain_regex += d.domain_regex_raw.len();
                    for re in &d.domain_regex_raw {
                        entries.push(InspectedRuleEntry {
                            rule_type: "DOMAIN-REGEX",
                            value: re.clone(),
                        });
                    }
                    if let Some(ref ag) = d.adguard_matcher {
                        let ag_rules = ag.dump();
                        counts.adguard += ag_rules.len();
                        for item in ag_rules {
                            entries.push(InspectedRuleEntry {
                                rule_type: "ADGUARD",
                                value: item,
                            });
                        }
                    }
                    if let Some(ref ips) = d.ip_set {
                        let cidrs = ips.dump_cidrs();
                        counts.ip_cidr += cidrs.len();
                        for c in cidrs {
                            entries.push(InspectedRuleEntry {
                                rule_type: "IP-CIDR",
                                value: c,
                            });
                        }
                    }
                    let proc_count =
                        d.process_names.len() + d.process_paths.len() + d.package_names.len();
                    counts.process += proc_count;
                    for p in &d.process_names {
                        entries.push(InspectedRuleEntry {
                            rule_type: "PROCESS-NAME",
                            value: p.clone(),
                        });
                    }
                    for p in &d.package_names {
                        entries.push(InspectedRuleEntry {
                            rule_type: "PACKAGE-NAME",
                            value: p.clone(),
                        });
                    }
                }
            }
        }

        for r in &self.rules {
            collect_rule(r, &mut counts, &mut entries);
        }
        counts.total = entries.len();
        InspectedCatalog { counts, entries }
    }

    fn catalog(&self) -> &InspectedCatalog {
        self.catalog.get_or_init(|| self.build_catalog())
    }
}

// ==================== Global Mtime-Validated Cache ====================

struct CachedEntry {
    file_len: u64,
    mtime_secs: u64,
    ruleset: Arc<CompiledRuleSet>,
}

static SRS_CACHE: OnceLock<RwLock<HashMap<String, CachedEntry>>> = OnceLock::new();

fn cache() -> &'static RwLock<HashMap<String, CachedEntry>> {
    SRS_CACHE.get_or_init(|| RwLock::new(HashMap::with_capacity(96)))
}

pub fn clear_srs_cache() {
    if let Ok(mut map) = cache().write() {
        map.clear();
    }
}

pub fn load_cached_srs(path: &str) -> Result<Arc<CompiledRuleSet>, String> {
    let meta = fs::metadata(path).map_err(|e| format!("stat failed: {e}"))?;
    let file_len = meta.len();
    let mtime_secs = meta
        .modified()
        .ok()
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .map(|d| d.as_secs())
        .unwrap_or(0);

    if let Ok(map) = cache().read() {
        if let Some(hit) = map.get(path) {
            if hit.file_len == file_len && hit.mtime_secs == mtime_secs {
                return Ok(Arc::clone(&hit.ruleset));
            }
        }
    }

    let bytes = fs::read(path).map_err(|e| format!("read failed: {e}"))?;
    let compiled = Arc::new(CompiledRuleSet::from_bytes(&bytes)?);

    if let Ok(mut map) = cache().write() {
        if map.len() > 160 {
            map.clear();
        }
        map.insert(
            path.to_string(),
            CachedEntry {
                file_len,
                mtime_secs,
                ruleset: Arc::clone(&compiled),
            },
        );
    }
    Ok(compiled)
}

#[derive(Deserialize)]
pub struct TagPathItem {
    pub tag: String,
    pub path: String,
}

pub fn build_match_context<'a>(
    kind: &'a str,
    target: &'a str,
    ip_str: &'a str,
    port: u16,
    network: &'a str,
) -> (Option<IpAddr>, MatchContext<'a>) {
    let parsed_ip = if !ip_str.trim().is_empty() {
        ip_str.trim().parse::<IpAddr>().ok()
    } else if kind == "ip" {
        target.trim().parse::<IpAddr>().ok()
    } else {
        None
    };

    let ctx = MatchContext {
        domain: if kind == "domain" && !target.is_empty() {
            Some(target)
        } else {
            None
        },
        ip: parsed_ip,
        port: if port > 0 { Some(port) } else { None },
        network: if network.is_empty() {
            None
        } else {
            Some(network)
        },
        process_name: if kind == "process" && !target.is_empty() {
            Some(target)
        } else {
            None
        },
        package_name: if kind == "package" && !target.is_empty() {
            Some(target)
        } else {
            None
        },
    };
    (parsed_ip, ctx)
}

pub fn match_first_tag_in_json_list(
    list_json: &str,
    kind: &str,
    target: &str,
    ip_str: &str,
    port: u16,
    network: &str,
) -> Option<String> {
    let items: Vec<TagPathItem> = serde_json::from_str(list_json).ok()?;
    let (_ip, ctx) = build_match_context(kind, target, ip_str, port, network);
    for item in items {
        if item.path.is_empty() {
            continue;
        }
        if let Ok(rs) = load_cached_srs(&item.path) {
            if rs.matches(&ctx) {
                return Some(item.tag);
            }
        }
    }
    None
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SrsInspectResponse<'a> {
    pub ok: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
    pub version: u8,
    pub file_size: u64,
    pub rule_count: usize,
    pub counts: RuleSetCounts,
    pub total_filtered: usize,
    pub entries: Vec<&'a InspectedRuleEntry>,
}

pub fn inspect_srs_file_json(
    path: &str,
    search_query: &str,
    type_filter: &str,
    offset: usize,
    limit: usize,
) -> String {
    let rs = match load_cached_srs(path) {
        Ok(r) => r,
        Err(err) => {
            let resp = SrsInspectResponse {
                ok: false,
                error: Some(err),
                version: 0,
                file_size: 0,
                rule_count: 0,
                counts: RuleSetCounts::default(),
                total_filtered: 0,
                entries: Vec::new(),
            };
            return serde_json::to_string(&resp).unwrap_or_else(|_| "{\"ok\":false}".to_string());
        }
    };

    let cat = rs.catalog();
    let q = search_query.trim().to_ascii_lowercase();
    let tf = type_filter.trim().to_ascii_uppercase();
    let filter_by_type = !tf.is_empty() && tf != "ALL";
    let capped_limit = limit.clamp(1, 500);

    // Also allow entering an actual IP or domain in search_query to check live membership!
    let query_ip = if !q.is_empty() {
        q.parse::<IpAddr>().ok()
    } else {
        None
    };

    let filtered_iter = cat.entries.iter().filter(|e| {
        if filter_by_type && e.rule_type != tf {
            return false;
        }
        if q.is_empty() {
            return true;
        }
        if e.value.to_ascii_lowercase().contains(&q) {
            return true;
        }
        // If user searched an IP address (e.g. `223.5.5.5`) inside a geoip `.srs`, highlight the containing CIDR!
        if let (Some(ip), "IP-CIDR") = (query_ip, e.rule_type) {
            if cidr_contains_ip(&e.value, ip) {
                return true;
            }
        }
        false
    });

    let mut total_filtered = 0usize;
    let mut page = Vec::with_capacity(capped_limit.min(128));
    for entry in filtered_iter {
        if total_filtered >= offset && page.len() < capped_limit {
            page.push(entry);
        }
        total_filtered += 1;
    }

    let resp = SrsInspectResponse {
        ok: true,
        error: None,
        version: rs.version,
        file_size: rs.file_size,
        rule_count: rs.rule_count(),
        counts: cat.counts.clone(),
        total_filtered,
        entries: page,
    };
    serde_json::to_string(&resp).unwrap_or_else(|_| "{\"ok\":false}".to_string())
}

fn cidr_contains_ip(cidr: &str, ip: IpAddr) -> bool {
    let Some((addr_s, bits_s)) = cidr.split_once('/') else {
        return false;
    };
    let Ok(bits) = bits_s.parse::<u32>() else {
        return false;
    };
    let Ok(net_ip) = addr_s.parse::<IpAddr>() else {
        return false;
    };
    match (net_ip, ip) {
        (IpAddr::V4(n), IpAddr::V4(t)) if bits <= 32 => {
            if bits == 0 {
                return true;
            }
            let mask = u32::MAX << (32 - bits);
            (u32::from(n) & mask) == (u32::from(t) & mask)
        }
        (IpAddr::V6(n), IpAddr::V6(t)) if bits <= 128 => {
            if bits == 0 {
                return true;
            }
            let mask = u128::MAX << (128 - bits);
            (u128::from(n) & mask) == (u128::from(t) & mask)
        }
        _ => false,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn decomposes_ip_ranges_into_exact_minimal_cidrs() {
        let mut out = Vec::new();
        // 1.0.1.0 ..= 1.0.3.255 -> 1.0.1.0/24 + 1.0.2.0/23
        decompose_v4_range(
            u32::from(Ipv4Addr::new(1, 0, 1, 0)),
            u32::from(Ipv4Addr::new(1, 0, 3, 255)),
            &mut out,
        );
        assert_eq!(out, vec!["1.0.1.0/24", "1.0.2.0/23"]);
    }

    #[test]
    fn parses_all_bundled_metacubex_srs_assets_and_matches_real_targets() {
        let rules_dir = Path::new(env!("CARGO_MANIFEST_DIR"))
            .parent()
            .and_then(|p| p.parent())
            .map(|root| root.join("assets").join("rulesets"))
            .expect("workspace root");

        if !rules_dir.is_dir() {
            return;
        }

        let mut loaded_count = 0usize;
        for entry in fs::read_dir(&rules_dir).expect("read assets/rulesets") {
            let entry = entry.expect("dir entry");
            let path = entry.path();
            if path.extension().and_then(|s| s.to_str()) != Some("srs") {
                continue;
            }
            let bytes = fs::read(&path).expect("read .srs");
            let rs = CompiledRuleSet::from_bytes(&bytes)
                .unwrap_or_else(|e| panic!("failed to parse {:?}: {e}", path.file_name()));
            assert!(rs.version >= 1);
            assert!(rs.rule_count() >= 1);
            loaded_count += 1;
        }
        assert!(loaded_count >= 15, "expected bundled .srs files, got {loaded_count}");

        // Verify real domain & IP matches against authentic MetaCubeX .srs binaries
        let openai_path = rules_dir.join("geosite-openai.srs");
        if openai_path.is_file() {
            let rs = load_cached_srs(&openai_path.to_string_lossy()).expect("openai srs");
            let (_, hit) = build_match_context("domain", "chatgpt.com", "", 443, "tcp");
            let (_, sub_hit) = build_match_context("domain", "api.openai.com", "", 443, "tcp");
            let (_, miss) = build_match_context("domain", "bilibili.com", "", 443, "tcp");
            assert!(rs.matches(&hit));
            assert!(rs.matches(&sub_hit));
            assert!(!rs.matches(&miss));

            let inspected = inspect_srs_file_json(&openai_path.to_string_lossy(), "openai", "ALL", 0, 50);
            assert!(inspected.contains("\"ok\":true"));
            assert!(inspected.contains("openai"));
        }

        let geoip_cn = rules_dir.join("geoip-cn.srs");
        if geoip_cn.is_file() {
            let rs = load_cached_srs(&geoip_cn.to_string_lossy()).expect("geoip-cn srs");
            let (_, cn_hit) = build_match_context("ip", "223.5.5.5", "", 443, "udp");
            let (_, us_miss) = build_match_context("ip", "8.8.8.8", "", 53, "udp");
            assert!(rs.matches(&cn_hit));
            assert!(!rs.matches(&us_miss));

            // Searching an IP inside geoip-cn Inspector must find its containing CIDR!
            let inspected = inspect_srs_file_json(&geoip_cn.to_string_lossy(), "223.5.5.5", "IP-CIDR", 0, 10);
            assert!(inspected.contains("\"totalFiltered\":1"));
        }
    }
}
