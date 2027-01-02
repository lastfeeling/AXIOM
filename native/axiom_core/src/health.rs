//! Network-scoped rolling node health registry with exponential time decay,
//! Empirical-Bayes prior shrinkage, tail-jitter & spike penalties, and bounded LRU memory.

use std::collections::{HashMap, VecDeque};
use std::sync::{OnceLock, RwLock};
use std::time::{SystemTime, UNIX_EPOCH};

use serde::{Deserialize, Serialize};

pub const EXPORT_SCHEMA_VERSION: u32 = 1;
pub const HALF_LIFE_SEC: f64 = 43_200.0;
pub const RETENTION_SEC: i64 = 7 * 86_400;
pub const MAX_SAMPLES_PER_NODE: usize = 48;
pub const MAX_NETWORK_KEYS: usize = 64;
pub const MAX_NODES_PER_NETWORK: usize = 512;

const PRIOR_WEIGHT: f64 = 2.5;
const PRIOR_LATENCY_MS: f64 = 80.0;

#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq)]
pub struct Observation {
    pub sec: i64,
    #[serde(rename = "delayMs", alias = "delay_ms")]
    pub delay_ms: i32,
}

#[derive(Debug, Clone)]
struct NodeSeries {
    last_touched_seq: u64,
    samples: VecDeque<Observation>,
}

#[derive(Debug, Clone)]
struct NetworkBucket {
    last_touched_seq: u64,
    last_touched_sec: i64,
    nodes: HashMap<String, NodeSeries>,
}

#[derive(Debug, Default, Clone)]
pub struct HealthRegistry {
    seq: u64,
    latest_sec: i64,
    networks: HashMap<String, NetworkBucket>,
}

#[derive(Debug, Deserialize)]
struct BatchSampleInput {
    #[serde(rename = "nodeId", alias = "node_id")]
    node_id: String,
    #[serde(rename = "delayMs", alias = "delay_ms")]
    delay_ms: i32,
    #[serde(default)]
    sec: Option<i64>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct NodeHealthScore {
    #[serde(rename = "nodeId")]
    pub node_id: String,
    pub score: i32,
    #[serde(rename = "effectiveMs")]
    pub effective_ms: i32,
    #[serde(rename = "medianMs")]
    pub median_ms: i32,
    #[serde(rename = "p90Ms")]
    pub p90_ms: i32,
    pub availability: f64,
    pub samples: usize,
    pub untested: bool,
}

#[derive(Debug, Serialize, Deserialize)]
struct PersistedNetwork {
    #[serde(rename = "lastTouchedSec", default)]
    last_touched_sec: i64,
    #[serde(default)]
    nodes: HashMap<String, Vec<Observation>>,
}

#[derive(Debug, Serialize, Deserialize)]
struct PersistedHealthPayload {
    version: u32,
    #[serde(rename = "referenceSec", default)]
    reference_sec: i64,
    #[serde(default)]
    networks: HashMap<String, PersistedNetwork>,
}

static GLOBAL_HEALTH: OnceLock<RwLock<HealthRegistry>> = OnceLock::new();

fn global_registry() -> &'static RwLock<HealthRegistry> {
    GLOBAL_HEALTH.get_or_init(|| RwLock::new(HealthRegistry::default()))
}

fn current_unix_sec() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(1)
}

fn resolve_now_sec(now_sec: i64) -> i64 {
    if now_sec > 0 {
        now_sec
    } else {
        current_unix_sec()
    }
}

fn normalize_network_key(raw: &str) -> String {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        "default".to_string()
    } else {
        trimmed.to_string()
    }
}

impl HealthRegistry {
    pub fn new() -> Self {
        Self::default()
    }

    fn next_seq(&mut self) -> u64 {
        self.seq = self.seq.wrapping_add(1);
        self.seq
    }

    pub fn clear(&mut self) {
        self.seq = 0;
        self.latest_sec = 0;
        self.networks.clear();
    }

    pub fn record_sample(&mut self, network_key: &str, node_id: &str, delay_ms: i32, now_sec: i64) {
        let node_trimmed = node_id.trim();
        if node_trimmed.is_empty() {
            return;
        }
        let ts = resolve_now_sec(now_sec);
        if ts > self.latest_sec {
            self.latest_sec = ts;
        }
        let net_key = normalize_network_key(network_key);

        if !self.networks.contains_key(&net_key) && self.networks.len() >= MAX_NETWORK_KEYS {
            if let Some(evict_key) = self
                .networks
                .iter()
                .min_by_key(|(_, bucket)| (bucket.last_touched_seq, bucket.last_touched_sec))
                .map(|(k, _)| k.clone())
            {
                self.networks.remove(&evict_key);
            }
        }

        let touch_seq = self.next_seq();
        let cutoff = ts.saturating_sub(RETENTION_SEC);
        let bucket = self
            .networks
            .entry(net_key)
            .or_insert_with(|| NetworkBucket {
                last_touched_seq: touch_seq,
                last_touched_sec: ts,
                nodes: HashMap::new(),
            });
        bucket.last_touched_seq = touch_seq;
        bucket.last_touched_sec = ts;

        if !bucket.nodes.contains_key(node_trimmed) && bucket.nodes.len() >= MAX_NODES_PER_NETWORK {
            if let Some(evict_node) = bucket
                .nodes
                .iter()
                .min_by_key(|(_, series)| series.last_touched_seq)
                .map(|(k, _)| k.clone())
            {
                bucket.nodes.remove(&evict_node);
            }
        }

        let series = bucket
            .nodes
            .entry(node_trimmed.to_string())
            .or_insert_with(|| NodeSeries {
                last_touched_seq: touch_seq,
                samples: VecDeque::with_capacity(MAX_SAMPLES_PER_NODE),
            });
        series.last_touched_seq = touch_seq;

        series.samples.retain(|obs| obs.sec >= cutoff);
        while series.samples.len() >= MAX_SAMPLES_PER_NODE {
            series.samples.pop_front();
        }
        series.samples.push_back(Observation { sec: ts, delay_ms });
    }

    pub fn record_batch_json(&mut self, network_key: &str, samples_json: &str, now_sec: i64) {
        let Ok(items) = serde_json::from_str::<Vec<BatchSampleInput>>(samples_json) else {
            return;
        };
        let fallback_ts = resolve_now_sec(now_sec);
        for item in items {
            let ts = item.sec.filter(|v| *v > 0).unwrap_or(fallback_ts);
            self.record_sample(network_key, &item.node_id, item.delay_ms, ts);
        }
    }

    pub fn score_node(&self, network_key: &str, node_id: &str, now_sec: i64) -> NodeHealthScore {
        let node_trimmed = node_id.trim();
        let ts = resolve_now_sec(now_sec);
        let net_key = normalize_network_key(network_key);

        let Some(series) = self
            .networks
            .get(&net_key)
            .and_then(|b| b.nodes.get(node_trimmed))
        else {
            return NodeHealthScore {
                node_id: node_trimmed.to_string(),
                score: -1,
                effective_ms: 0,
                median_ms: 0,
                p90_ms: 0,
                availability: 0.0,
                samples: 0,
                untested: true,
            };
        };

        compute_score_from_samples(node_trimmed, &series.samples, ts)
    }

    pub fn score_nodes(&mut self, network_key: &str, node_ids: &[String], now_sec: i64) -> Vec<NodeHealthScore> {
        let ts = resolve_now_sec(now_sec);
        if ts > self.latest_sec {
            self.latest_sec = ts;
        }
        let net_key = normalize_network_key(network_key);
        if self.networks.contains_key(&net_key) {
            let seq = self.next_seq();
            if let Some(bucket) = self.networks.get_mut(&net_key) {
                bucket.last_touched_seq = seq;
            }
        }
        node_ids
            .iter()
            .map(|id| self.score_node(&net_key, id, ts))
            .collect()
    }

    pub fn export_json(&self) -> String {
        let max_sample_sec = self
            .networks
            .values()
            .flat_map(|b| b.nodes.values())
            .flat_map(|s| s.samples.iter())
            .map(|o| o.sec)
            .max()
            .unwrap_or(0);

        let ref_sec = self.latest_sec.max(max_sample_sec);
        let cutoff = if ref_sec > 0 {
            ref_sec.saturating_sub(RETENTION_SEC)
        } else {
            i64::MIN
        };

        let mut persisted_networks = HashMap::new();
        for (net_key, bucket) in &self.networks {
            let mut persisted_nodes = HashMap::new();
            for (node_id, series) in &bucket.nodes {
                let mut kept: Vec<Observation> = series
                    .samples
                    .iter()
                    .copied()
                    .filter(|obs| obs.sec >= cutoff)
                    .collect();
                if kept.len() > MAX_SAMPLES_PER_NODE {
                    let drop_count = kept.len() - MAX_SAMPLES_PER_NODE;
                    kept.drain(0..drop_count);
                }
                if !kept.is_empty() {
                    persisted_nodes.insert(node_id.clone(), kept);
                }
            }
            if !persisted_nodes.is_empty() {
                persisted_networks.insert(
                    net_key.clone(),
                    PersistedNetwork {
                        last_touched_sec: bucket.last_touched_sec,
                        nodes: persisted_nodes,
                    },
                );
            }
        }

        let payload = PersistedHealthPayload {
            version: EXPORT_SCHEMA_VERSION,
            reference_sec: ref_sec,
            networks: persisted_networks,
        };
        serde_json::to_string(&payload)
            .unwrap_or_else(|_| "{\"version\":1,\"referenceSec\":0,\"networks\":{}}".to_string())
    }

    pub fn import_json(&mut self, raw_json: &str) -> bool {
        let trimmed = raw_json.trim();
        if trimmed.is_empty() {
            return false;
        }
        let Ok(payload) = serde_json::from_str::<PersistedHealthPayload>(trimmed) else {
            return false;
        };
        if payload.version != EXPORT_SCHEMA_VERSION {
            return false;
        }

        let max_sample_sec = payload
            .networks
            .values()
            .flat_map(|b| b.nodes.values())
            .flat_map(|v| v.iter())
            .map(|o| o.sec)
            .max()
            .unwrap_or(0);

        let ref_sec = payload.reference_sec.max(max_sample_sec);
        let cutoff = if ref_sec > 0 {
            ref_sec.saturating_sub(RETENTION_SEC)
        } else {
            i64::MIN
        };

        let mut net_entries: Vec<(String, PersistedNetwork, i64)> = payload
            .networks
            .into_iter()
            .map(|(k, v)| {
                let net_max = v
                    .nodes
                    .values()
                    .flat_map(|s| s.iter())
                    .map(|o| o.sec)
                    .max()
                    .unwrap_or(0)
                    .max(v.last_touched_sec);
                (normalize_network_key(&k), v, net_max)
            })
            .collect();

        // Sort oldest -> newest so newest networks get higher LRU seq and cap at MAX_NETWORK_KEYS
        net_entries.sort_by_key(|(_, _, net_max)| *net_max);
        if net_entries.len() > MAX_NETWORK_KEYS {
            let drop_count = net_entries.len() - MAX_NETWORK_KEYS;
            net_entries.drain(0..drop_count);
        }

        let mut next_registry = HealthRegistry {
            seq: 0,
            latest_sec: ref_sec,
            networks: HashMap::new(),
        };

        for (net_key, persisted_net, net_max) in net_entries {
            let net_seq = next_registry.next_seq();
            let mut node_map = HashMap::new();

            let mut node_entries: Vec<(String, Vec<Observation>, i64)> = persisted_net
                .nodes
                .into_iter()
                .filter_map(|(node_id, mut list)| {
                    let clean_id = node_id.trim().to_string();
                    if clean_id.is_empty() {
                        return None;
                    }
                    list.retain(|obs| obs.sec >= cutoff);
                    list.sort_by_key(|obs| obs.sec);
                    if list.len() > MAX_SAMPLES_PER_NODE {
                        let drop_n = list.len() - MAX_SAMPLES_PER_NODE;
                        list.drain(0..drop_n);
                    }
                    if list.is_empty() {
                        return None;
                    }
                    let last_sec = list.last().map(|o| o.sec).unwrap_or(0);
                    Some((clean_id, list, last_sec))
                })
                .collect();

            node_entries.sort_by_key(|(_, _, last_sec)| *last_sec);
            if node_entries.len() > MAX_NODES_PER_NETWORK {
                let drop_n = node_entries.len() - MAX_NODES_PER_NETWORK;
                node_entries.drain(0..drop_n);
            }

            for (clean_id, list, _) in node_entries {
                let node_seq = next_registry.next_seq();
                node_map.insert(
                    clean_id,
                    NodeSeries {
                        last_touched_seq: node_seq,
                        samples: VecDeque::from(list),
                    },
                );
            }

            if !node_map.is_empty() {
                next_registry.networks.insert(
                    net_key,
                    NetworkBucket {
                        last_touched_seq: net_seq,
                        last_touched_sec: net_max,
                        nodes: node_map,
                    },
                );
            }
        }

        *self = next_registry;
        true
    }
}

fn weighted_quantile(sorted: &[(f64, f64)], total_weight: f64, q: f64) -> f64 {
    if sorted.is_empty() {
        return 0.0;
    }
    if sorted.len() == 1 || total_weight <= 0.0 {
        return sorted[0].0;
    }
    let target = q.clamp(0.0, 1.0) * total_weight;
    let first_center = 0.5 * sorted[0].1;
    if target <= first_center {
        return sorted[0].0;
    }
    let mut cum_before = sorted[0].1;
    let mut prev_center = first_center;
    for i in 1..sorted.len() {
        let w = sorted[i].1;
        let curr_center = cum_before + 0.5 * w;
        if target <= curr_center {
            let span = curr_center - prev_center;
            if span <= 1e-12 {
                return sorted[i].0;
            }
            let t = ((target - prev_center) / span).clamp(0.0, 1.0);
            return sorted[i - 1].0 + t * (sorted[i].0 - sorted[i - 1].0);
        }
        cum_before += w;
        prev_center = curr_center;
    }
    sorted[sorted.len() - 1].0
}

fn compute_score_from_samples(
    node_id: &str,
    samples: &VecDeque<Observation>,
    now_sec: i64,
) -> NodeHealthScore {
    let cutoff = now_sec.saturating_sub(RETENTION_SEC);
    let mut total_samples = 0usize;
    let mut ok_count = 0usize;
    let mut w_all = 0.0_f64;
    let mut ok_weight = 0.0_f64;
    let mut ok_samples: Vec<(f64, f64)> = Vec::with_capacity(samples.len());

    for obs in samples {
        if obs.sec < cutoff {
            continue;
        }
        total_samples += 1;
        let age = (now_sec - obs.sec).max(0) as f64;
        let w = 0.5_f64.powf(age / HALF_LIFE_SEC);
        w_all += w;
        if obs.delay_ms > 0 {
            ok_count += 1;
            ok_weight += w;
            ok_samples.push((obs.delay_ms as f64, w));
        }
    }

    if total_samples == 0 {
        return NodeHealthScore {
            node_id: node_id.to_string(),
            score: -1,
            effective_ms: 0,
            median_ms: 0,
            p90_ms: 0,
            availability: 0.0,
            samples: 0,
            untested: true,
        };
    }

    if ok_count == 0 || ok_weight <= 0.0 {
        return NodeHealthScore {
            node_id: node_id.to_string(),
            score: 0,
            effective_ms: 99_999,
            median_ms: 0,
            p90_ms: 0,
            availability: 0.0,
            samples: total_samples,
            untested: false,
        };
    }

    let avail = if w_all > 0.0 {
        (ok_weight / w_all).clamp(0.0, 1.0)
    } else {
        0.0
    };

    ok_samples.sort_by(|a, b| a.0.total_cmp(&b.0));
    let median_ms = weighted_quantile(&ok_samples, ok_weight, 0.50);
    let p90_ms = weighted_quantile(&ok_samples, ok_weight, 0.90).max(median_ms);

    let shrunk_ms =
        (ok_weight * median_ms + PRIOR_WEIGHT * PRIOR_LATENCY_MS) / (ok_weight + PRIOR_WEIGHT);

    let spike_threshold = (2.0 * median_ms).max(median_ms + 100.0);
    let spike_weight: f64 = ok_samples
        .iter()
        .filter(|(ms, _)| *ms > spike_threshold)
        .map(|(_, w)| *w)
        .sum();
    let weighted_spike_ratio = (spike_weight / ok_weight).clamp(0.0, 1.0);
    let jitter_penalty_ms =
        0.35 * (p90_ms - median_ms).max(0.0) + 120.0 * weighted_spike_ratio;

    let avail_sq = avail * avail;
    let effective_ms_f = (shrunk_ms + jitter_penalty_ms) / avail_sq.max(0.08);

    let raw_score = 100.0
        * avail_sq
        * (1.0 / (1.0 + (effective_ms_f - 30.0).max(0.0) / 350.0));
    let score = (raw_score.round() as i32).clamp(1, 100);
    let effective_ms = (effective_ms_f.round() as i32).clamp(1, 99_999);
    let median_i = (median_ms.round() as i32).max(1);
    let p90_i = (p90_ms.round() as i32).max(median_i);
    let avail_rounded = (avail * 10_000.0).round() / 10_000.0;

    NodeHealthScore {
        node_id: node_id.to_string(),
        score,
        effective_ms,
        median_ms: median_i,
        p90_ms: p90_i,
        availability: avail_rounded,
        samples: total_samples,
        untested: false,
    }
}

pub fn record_sample(network_key: &str, node_id: &str, delay_ms: i32, now_sec: i64) {
    let mut guard = global_registry()
        .write()
        .unwrap_or_else(|e| e.into_inner());
    guard.record_sample(network_key, node_id, delay_ms, now_sec);
}

pub fn record_batch_json(network_key: &str, samples_json: &str, now_sec: i64) {
    let mut guard = global_registry()
        .write()
        .unwrap_or_else(|e| e.into_inner());
    guard.record_batch_json(network_key, samples_json, now_sec);
}

pub fn score_nodes_json(network_key: &str, node_ids_json: &str, now_sec: i64) -> String {
    let Ok(node_ids) = serde_json::from_str::<Vec<String>>(node_ids_json) else {
        return "[]".to_string();
    };
    let mut guard = global_registry()
        .write()
        .unwrap_or_else(|e| e.into_inner());
    let scores = guard.score_nodes(network_key, &node_ids, now_sec);
    serde_json::to_string(&scores).unwrap_or_else(|_| "[]".to_string())
}

pub fn export_json() -> String {
    let guard = global_registry().read().unwrap_or_else(|e| e.into_inner());
    guard.export_json()
}

pub fn import_json(raw_json: &str) -> bool {
    let mut guard = global_registry()
        .write()
        .unwrap_or_else(|e| e.into_inner());
    guard.import_json(raw_json)
}

pub fn clear() {
    let mut guard = global_registry()
        .write()
        .unwrap_or_else(|e| e.into_inner());
    guard.clear();
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn stable_60ms_node_beats_flapping_timeout_and_spike_nodes() {
        let mut reg = HealthRegistry::new();
        let now = 1_700_000_000_i64;

        for i in 0..16 {
            let ts = now - (16 - i) * 60;
            reg.record_sample("gw:192.168.1.1", "stable_60", 60, ts);

            // Flapping timeout node: alternates 35ms and timeout (-1)
            let flap_timeout_ms = if i % 2 == 0 { 35 } else { -1 };
            reg.record_sample("gw:192.168.1.1", "flap_timeout", flap_timeout_ms, ts);

            // Flapping spike node: 35ms most of the time, periodic 600ms spikes
            let flap_spike_ms = if i % 3 == 0 { 600 } else { 35 };
            reg.record_sample("gw:192.168.1.1", "flap_spike", flap_spike_ms, ts);
        }

        let stable = reg.score_node("gw:192.168.1.1", "stable_60", now);
        let flap_timeout = reg.score_node("gw:192.168.1.1", "flap_timeout", now);
        let flap_spike = reg.score_node("gw:192.168.1.1", "flap_spike", now);
        let untested = reg.score_node("gw:192.168.1.1", "never_seen", now);

        assert!(untested.untested);
        assert_eq!(untested.score, -1);

        assert!(
            stable.score > flap_timeout.score,
            "stable score {} should beat flap_timeout score {}",
            stable.score,
            flap_timeout.score
        );
        assert!(
            stable.effective_ms < flap_timeout.effective_ms,
            "stable effective_ms {} should be lower than flap_timeout effective_ms {}",
            stable.effective_ms,
            flap_timeout.effective_ms
        );

        assert!(
            stable.score > flap_spike.score,
            "stable score {} should beat flap_spike score {}",
            stable.score,
            flap_spike.score
        );
        assert!(
            stable.effective_ms < flap_spike.effective_ms,
            "stable effective_ms {} should be lower than flap_spike effective_ms {}",
            stable.effective_ms,
            flap_spike.effective_ms
        );
    }

    #[test]
    fn empirical_bayes_shrinkage_prevents_single_lucky_ping_beating_proven_node() {
        let mut reg = HealthRegistry::new();
        let now = 1_700_000_000_i64;

        reg.record_sample("gw:192.168.1.1", "lucky_once", 35, now);
        for i in 0..20 {
            reg.record_sample("gw:192.168.1.1", "proven_48", 48, now - i * 30);
        }

        let lucky = reg.score_node("gw:192.168.1.1", "lucky_once", now);
        let proven = reg.score_node("gw:192.168.1.1", "proven_48", now);

        assert!(
            proven.effective_ms < lucky.effective_ms,
            "proven 48ms effective_ms {} should beat 1-sample 35ms effective_ms {}",
            proven.effective_ms,
            lucky.effective_ms
        );
        assert!(proven.score > lucky.score);
    }

    #[test]
    fn network_isolation_keeps_gateway_and_cellular_scores_independent() {
        let mut reg = HealthRegistry::new();
        let now = 1_700_000_000_i64;

        for _ in 0..10 {
            reg.record_sample("gw:192.168.1.1", "node_hk", 45, now);
            reg.record_sample("cellular", "node_hk", -1, now);
        }

        let home_score = reg.score_node("gw:192.168.1.1", "node_hk", now);
        let cell_score = reg.score_node("cellular", "node_hk", now);
        let other_wifi = reg.score_node("gw:10.0.0.1", "node_hk", now);

        assert!(home_score.score >= 85);
        assert_eq!(home_score.availability, 1.0);
        assert_eq!(cell_score.score, 0);
        assert_eq!(cell_score.effective_ms, 99_999);
        assert_eq!(cell_score.availability, 0.0);
        assert!(other_wifi.untested);
        assert_eq!(other_wifi.score, -1);
    }

    #[test]
    fn twelve_hour_exponential_decay_lets_recent_recovery_overcome_two_day_old_outage() {
        let mut reg = HealthRegistry::new();
        let outage_time = 1_700_000_000_i64;

        // 10 consecutive timeouts during an outage
        for i in 0..10 {
            reg.record_sample("gw:192.168.1.1", "node_jp", -1, outage_time + i * 30);
        }
        let during_outage = reg.score_node("gw:192.168.1.1", "node_jp", outage_time + 300);
        assert_eq!(during_outage.score, 0);
        assert_eq!(during_outage.effective_ms, 99_999);

        // Two days (48h = 4 half-lives) later, node recovers with 8 clean 52ms samples
        let recovery_time = outage_time + 48 * 3600;
        for i in 0..8 {
            reg.record_sample(
                "gw:192.168.1.1",
                "node_jp",
                52,
                recovery_time - (8 - i) * 30,
            );
        }

        let recovered = reg.score_node("gw:192.168.1.1", "node_jp", recovery_time);
        assert!(
            recovered.availability > 0.90,
            "recovered availability {} should exceed 0.90 after 4 half-lives",
            recovered.availability
        );
        assert!(
            recovered.score >= 70,
            "recovered score {} should exceed 70",
            recovered.score
        );
        assert!(recovered.effective_ms < 85);
    }

    #[test]
    fn export_import_round_trip_prunes_stale_samples_and_resists_malformed_json() {
        let mut reg = HealthRegistry::new();
        let base = 1_700_000_000_i64;

        // Old sample (> 7 days before latest) should be pruned automatically
        reg.record_sample("gw:192.168.1.1", "stale_only", 40, base);
        let latest = base + 8 * 86_400;
        for i in 0..6 {
            reg.record_sample("gw:192.168.1.1", "fresh_node", 55, latest - i * 60);
        }

        let exported = reg.export_json();
        assert!(exported.contains("\"version\":1"));
        assert!(!exported.contains("stale_only"));

        let mut restored = HealthRegistry::new();
        assert!(restored.import_json(&exported));

        let fresh_before = reg.score_node("gw:192.168.1.1", "fresh_node", latest);
        let fresh_after = restored.score_node("gw:192.168.1.1", "fresh_node", latest);
        assert_eq!(fresh_before, fresh_after);

        // Malformed JSON and wrong schema version must return false without corrupting existing data
        assert!(!restored.import_json(""));
        assert!(!restored.import_json("{not valid json"));
        assert!(!restored.import_json("{\"version\":99,\"networks\":{}}"));

        let still_intact = restored.score_node("gw:192.168.1.1", "fresh_node", latest);
        assert_eq!(still_intact, fresh_before);
    }

    #[test]
    fn enforces_rolling_48_sample_cap_and_64_network_lru_cap() {
        let mut reg = HealthRegistry::new();
        let now = 1_700_000_000_i64;

        for i in 0..80 {
            reg.record_sample("net_main", "n1", 50 + (i % 5), now + i as i64);
        }
        let s = reg.score_node("net_main", "n1", now + 100);
        assert_eq!(s.samples, MAX_SAMPLES_PER_NODE);

        // Insert 70 distinct networks; oldest networks should be evicted keeping 64
        for k in 0..70 {
            let net = format!("gw:10.0.0.{k}");
            reg.record_sample(&net, "n1", 45, now + 200 + k as i64);
        }
        assert_eq!(reg.networks.len(), MAX_NETWORK_KEYS);
        assert!(reg.score_node("gw:10.0.0.69", "n1", now + 300).score > 0);
        assert!(reg.score_node("gw:10.0.0.0", "n1", now + 300).untested);
    }
}
