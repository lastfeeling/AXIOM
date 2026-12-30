//! High-throughput subscription parser for Share URIs (`vless://`, `vmess://`, `trojan://`,
//! `ss://`, `hy2://`, `hysteria2://`, `tuic://`, `anytls://`, `tsubasa://`, `wireguard://`,
//! `socks5://`, `http(s)://`), flexible Base64 bundles, and Clash / Mihomo YAML `proxies:` lists.

use std::collections::BTreeMap;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{SystemTime, UNIX_EPOCH};

use base64::engine::general_purpose::{STANDARD, STANDARD_NO_PAD, URL_SAFE, URL_SAFE_NO_PAD};
use base64::Engine;
use percent_encoding::percent_decode_str;
use serde::Serialize;
use serde_json::Value as JsonValue;
use serde_yaml::Value as YamlValue;
use url::Url;

static ID_SEQ: AtomicU64 = AtomicU64::new(1);

fn next_node_id() -> String {
    let micros = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_micros() as u64)
        .unwrap_or(0);
    let seq = ID_SEQ.fetch_add(1, Ordering::Relaxed);
    format!("n_{micros:x}_{seq:x}")
}

pub fn decode_base64_flexible(raw: &str) -> Option<Vec<u8>> {
    let cleaned: String = raw.chars().filter(|c| !c.is_ascii_whitespace()).collect();
    if cleaned.is_empty() {
        return None;
    }
    let unpadded = cleaned.trim_end_matches('=');
    STANDARD
        .decode(&cleaned)
        .or_else(|_| URL_SAFE.decode(&cleaned))
        .or_else(|_| STANDARD_NO_PAD.decode(unpadded))
        .or_else(|_| URL_SAFE_NO_PAD.decode(unpadded))
        .ok()
}

fn url_decode(raw: &str) -> String {
    percent_decode_str(raw).decode_utf8_lossy().into_owned()
}

fn is_truthy(opt: Option<&str>) -> bool {
    matches!(
        opt.map(|s| s.trim().to_ascii_lowercase()).as_deref(),
        Some("1" | "true" | "yes" | "on")
    )
}

fn normalize_transport(raw: Option<&str>) -> &'static str {
    match raw.map(|s| s.trim().to_ascii_lowercase()).as_deref() {
        Some("ws" | "websocket") => "ws",
        Some("grpc" | "gun") => "grpc",
        Some("http" | "h2") => "http",
        Some("httpupgrade" | "http-upgrade") => "httpUpgrade",
        Some("quic") => "quic",
        _ => "tcp",
    }
}

fn normalize_tls(raw: Option<&str>) -> &'static str {
    match raw.map(|s| s.trim().to_ascii_lowercase()).as_deref() {
        Some("reality") => "reality",
        Some("tls" | "xtls" | "ssl" | "1" | "true") => "tls",
        _ => "none",
    }
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ParsedNodeJson {
    pub id: String,
    pub group_id: String,
    pub name: String,
    pub protocol: &'static str,
    pub server: String,
    pub port: u16,
    pub uuid: String,
    pub password: String,
    pub username: String,
    pub method: String,
    pub flow: String,
    pub alter_id: i32,
    pub transport: &'static str,
    pub path: String,
    pub host: String,
    pub service_name: String,
    pub headers: BTreeMap<String, String>,
    pub tls: &'static str,
    pub sni: String,
    pub alpn: Vec<String>,
    pub fingerprint: String,
    pub allow_insecure: bool,
    pub reality_public_key: String,
    pub reality_short_id: String,
    pub reality_spider_x: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub up_mbps: Option<i32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub down_mbps: Option<i32>,
    pub obfs_type: String,
    pub obfs_password: String,
    pub server_ports: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub hop_interval_sec: Option<i32>,
    pub congestion_control: String,
    pub udp_relay_mode: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub idle_session_check_interval: Option<i32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub idle_session_timeout: Option<i32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub min_idle_session: Option<i32>,
    pub plugin: String,
    pub plugin_opts: String,
    #[serde(skip_serializing_if = "String::is_empty")]
    pub wg_private_key: String,
    #[serde(skip_serializing_if = "String::is_empty")]
    pub wg_public_key: String,
    #[serde(skip_serializing_if = "String::is_empty")]
    pub wg_pre_shared_key: String,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub wg_local_addresses: Vec<String>,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub wg_reserved: Vec<u8>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub wg_mtu: Option<i32>,
    pub tsubasa_fec: bool,
    pub tsubasa_obfs: bool,
    pub tsubasa_look: String,
    pub tsubasa_look_name: String,
    pub tsubasa_paths: i32,
    pub tls_fragment: bool,
    pub tls_record_fragment: bool,
    pub ech_enabled: bool,
    pub ech_config: String,
}

impl ParsedNodeJson {
    fn base(group_id: &str, protocol: &'static str, name: String, server: String, port: u16) -> Self {
        Self {
            id: next_node_id(),
            group_id: group_id.to_string(),
            name,
            protocol,
            server,
            port,
            uuid: String::new(),
            password: String::new(),
            username: String::new(),
            method: String::new(),
            flow: String::new(),
            alter_id: 0,
            transport: "tcp",
            path: String::new(),
            host: String::new(),
            service_name: String::new(),
            headers: BTreeMap::new(),
            tls: "none",
            sni: String::new(),
            alpn: Vec::new(),
            fingerprint: String::new(),
            allow_insecure: false,
            reality_public_key: String::new(),
            reality_short_id: String::new(),
            reality_spider_x: String::new(),
            up_mbps: None,
            down_mbps: None,
            obfs_type: String::new(),
            obfs_password: String::new(),
            server_ports: String::new(),
            hop_interval_sec: None,
            congestion_control: "bbr".to_string(),
            udp_relay_mode: "native".to_string(),
            idle_session_check_interval: None,
            idle_session_timeout: None,
            min_idle_session: None,
            plugin: String::new(),
            plugin_opts: String::new(),
            wg_private_key: String::new(),
            wg_public_key: String::new(),
            wg_pre_shared_key: String::new(),
            wg_local_addresses: Vec::new(),
            wg_reserved: Vec::new(),
            wg_mtu: None,
            tsubasa_fec: true,
            tsubasa_obfs: false,
            tsubasa_look: "quic".to_string(),
            tsubasa_look_name: String::new(),
            tsubasa_paths: 4,
            tls_fragment: false,
            tls_record_fragment: false,
            ech_enabled: false,
            ech_config: String::new(),
        }
    }
}

fn clean_url_host(url: &Url) -> Option<String> {
    let h = url.host_str()?;
    let trimmed = h.trim_start_matches('[').trim_end_matches(']');
    if trimmed.is_empty() {
        None
    } else {
        Some(trimmed.to_string())
    }
}

fn query_map(url: &Url) -> BTreeMap<String, String> {
    url.query_pairs()
        .map(|(k, v)| (k.into_owned(), v.into_owned()))
        .collect()
}

fn fragment_or_default(url: &Url, host: &str, port: u16) -> String {
    match url.fragment() {
        Some(f) if !f.trim().is_empty() => {
            let dec = url_decode(f).trim().to_string();
            if dec.is_empty() {
                format!("{host}:{port}")
            } else {
                dec
            }
        }
        _ => format!("{host}:{port}"),
    }
}

fn split_csv(opt: Option<&String>) -> Vec<String> {
    opt.map(|s| {
        s.split(',')
            .map(|p| p.trim().to_string())
            .filter(|p| !p.is_empty())
            .collect()
    })
    .unwrap_or_default()
}

fn parse_ech_param(opt: Option<&String>) -> (bool, String) {
    let Some(raw) = opt else {
        return (false, String::new());
    };
    let v = raw.trim();
    if v.is_empty() || matches!(v.to_ascii_lowercase().as_str(), "0" | "false" | "off" | "none") {
        return (false, String::new());
    }
    if matches!(v.to_ascii_lowercase().as_str(), "1" | "true" | "yes" | "on") {
        return (true, String::new());
    }
    (true, v.to_string())
}

fn parse_duration_sec(raw: &str) -> Option<i32> {
    let s = raw.trim().to_ascii_lowercase();
    if s.is_empty() {
        return None;
    }
    if let Ok(v) = s.parse::<i32>() {
        return Some(v);
    }
    let split_idx = s.find(|c: char| !c.is_ascii_digit())?;
    let num = s[..split_idx].parse::<i32>().ok()?;
    match s[split_idx..].trim() {
        "h" => Some(num * 3600),
        "m" => Some(num * 60),
        "s" => Some(num),
        "ms" => Some((num + 999) / 1000),
        _ => Some(num),
    }
}

fn parse_bandwidth_mbps(raw: &str) -> Option<i32> {
    let s = raw.trim().to_ascii_lowercase();
    let start = s.find(|c: char| c.is_ascii_digit())?;
    let digits: String = s[start..].chars().take_while(|c| c.is_ascii_digit()).collect();
    let val = digits.parse::<i32>().ok()?;
    if s.contains("gbps") {
        Some(val * 1000)
    } else {
        Some(val)
    }
}

fn parse_wg_reserved_str(raw: &str) -> Vec<u8> {
    let s = raw.trim().trim_start_matches('[').trim_end_matches(']').trim();
    if s.is_empty() {
        return Vec::new();
    }
    let parts: Vec<Option<u8>> = s
        .split(|c: char| c == ',' || c.is_ascii_whitespace())
        .filter(|p| !p.is_empty())
        .map(|p| p.parse::<u8>().ok())
        .collect();
    if parts.len() == 3 && parts.iter().all(|o| o.is_some()) {
        return parts.into_iter().flatten().collect();
    }
    if let Some(bytes) = decode_base64_flexible(s) {
        if bytes.len() == 3 {
            return bytes;
        }
    }
    Vec::new()
}

pub fn parse_share_uri_line(raw_line: &str, group_id: &str) -> Option<ParsedNodeJson> {
    let line = raw_line.trim();
    if line.is_empty() || line.starts_with('#') {
        return None;
    }
    let scheme_idx = line.find("://")?;
    if scheme_idx == 0 {
        return None;
    }
    let scheme = line[..scheme_idx].to_ascii_lowercase();
    match scheme.as_str() {
        "vless" => parse_vless_uri(line, group_id),
        "vmess" => parse_vmess_uri(line, group_id),
        "trojan" => parse_trojan_uri(line, group_id),
        "ss" => parse_ss_uri(line, group_id),
        "hy2" | "hysteria2" => parse_hy2_uri(line, group_id),
        "tuic" => parse_tuic_uri(line, group_id),
        "anytls" => parse_anytls_uri(line, group_id),
        "tsubasa" => parse_tsubasa_uri(line, group_id),
        "wg" | "wireguard" => parse_wg_uri(line, group_id),
        "socks" | "socks5" => parse_socks_http_uri(line, group_id, "socks", false),
        "http" => parse_socks_http_uri(line, group_id, "http", false),
        "https" => parse_socks_http_uri(line, group_id, "http", true),
        _ => None,
    }
}

fn apply_common_query_tls(node: &mut ParsedNodeJson, q: &BTreeMap<String, String>, default_tls: &'static str) {
    node.tls = match q.get("security") {
        Some(sec) => normalize_tls(Some(sec)),
        None => default_tls,
    };
    node.sni = q
        .get("sni")
        .or_else(|| q.get("peer"))
        .cloned()
        .unwrap_or_default();
    node.alpn = split_csv(q.get("alpn"));
    node.fingerprint = q
        .get("fp")
        .or_else(|| q.get("fingerprint"))
        .cloned()
        .unwrap_or_default();
    node.allow_insecure = is_truthy(
        q.get("allowInsecure")
            .or_else(|| q.get("insecure"))
            .map(String::as_str),
    );
    node.reality_public_key = q.get("pbk").cloned().unwrap_or_default();
    node.reality_short_id = q.get("sid").cloned().unwrap_or_default();
    node.reality_spider_x = q.get("spx").cloned().unwrap_or_default();
    if !node.reality_public_key.is_empty() {
        node.tls = "reality";
    }
    node.tls_fragment = is_truthy(
        q.get("fragment")
            .or_else(|| q.get("tls_fragment"))
            .map(String::as_str),
    );
    node.tls_record_fragment = is_truthy(
        q.get("record_fragment")
            .or_else(|| q.get("tls_record_fragment"))
            .map(String::as_str),
    );
    let (ech_on, ech_cfg) = parse_ech_param(q.get("ech"));
    node.ech_enabled = ech_on;
    node.ech_config = ech_cfg;
}

fn parse_vless_uri(line: &str, group_id: &str) -> Option<ParsedNodeJson> {
    let url = Url::parse(line).ok()?;
    let host = clean_url_host(&url)?;
    let port = url.port().unwrap_or(443);
    let q = query_map(&url);
    let mut node = ParsedNodeJson::base(
        group_id,
        "vless",
        fragment_or_default(&url, &host, port),
        host,
        port,
    );
    node.uuid = url_decode(url.username());
    node.flow = q.get("flow").cloned().unwrap_or_default();
    node.transport = normalize_transport(q.get("type").map(String::as_str));
    node.path = q.get("path").cloned().unwrap_or_default();
    node.host = q.get("host").cloned().unwrap_or_default();
    node.service_name = q
        .get("serviceName")
        .or_else(|| q.get("service_name"))
        .cloned()
        .unwrap_or_default();
    apply_common_query_tls(&mut node, &q, "none");
    Some(node)
}

fn parse_vmess_uri(line: &str, group_id: &str) -> Option<ParsedNodeJson> {
    let payload = line.get(8..)?.trim();
    if !payload.contains('@') {
        let bytes = decode_base64_flexible(payload)?;
        let map: serde_json::Map<String, JsonValue> = serde_json::from_slice(&bytes).ok()?;
        let str_field = |k: &str| -> String {
            match map.get(k) {
                Some(JsonValue::String(s)) => s.trim().to_string(),
                Some(JsonValue::Number(n)) => n.to_string(),
                Some(JsonValue::Bool(b)) => b.to_string(),
                _ => String::new(),
            }
        };
        let server = str_field("add");
        if server.is_empty() {
            return None;
        }
        let port = str_field("port").parse::<u16>().unwrap_or(443);
        let ps = str_field("ps");
        let name = if ps.is_empty() {
            format!("{server}:{port}")
        } else {
            ps
        };
        let mut node = ParsedNodeJson::base(group_id, "vmess", name, server, port);
        node.uuid = str_field("id");
        node.alter_id = str_field("aid").parse::<i32>().unwrap_or(0);
        let scy = str_field("scy");
        node.method = if scy.is_empty() { "auto".to_string() } else { scy };
        let net = str_field("net");
        node.transport = normalize_transport(if net.is_empty() { None } else { Some(&net) });
        node.host = str_field("host");
        node.path = str_field("path");
        if node.transport == "grpc" {
            node.service_name = node.path.clone();
        }
        let tls_s = str_field("tls");
        node.tls = normalize_tls(Some(&tls_s));
        let sni = str_field("sni");
        node.sni = if sni.is_empty() { node.host.clone() } else { sni };
        let alpn_s = str_field("alpn");
        node.alpn = split_csv(Some(&alpn_s));
        node.fingerprint = str_field("fp");
        let skip = str_field("skip-cert-verify");
        node.allow_insecure = is_truthy(Some(&skip));
        return Some(node);
    }

    let url = Url::parse(line).ok()?;
    let host = clean_url_host(&url)?;
    let port = url.port().unwrap_or(443);
    let q = query_map(&url);
    let mut node = ParsedNodeJson::base(
        group_id,
        "vmess",
        fragment_or_default(&url, &host, port),
        host,
        port,
    );
    node.uuid = url_decode(url.username());
    node.method = q
        .get("encryption")
        .or_else(|| q.get("scy"))
        .cloned()
        .unwrap_or_else(|| "auto".to_string());
    node.transport = normalize_transport(q.get("type").map(String::as_str));
    node.path = q.get("path").cloned().unwrap_or_default();
    node.host = q.get("host").cloned().unwrap_or_default();
    node.service_name = q.get("serviceName").cloned().unwrap_or_default();
    apply_common_query_tls(&mut node, &q, "none");
    Some(node)
}

fn parse_trojan_uri(line: &str, group_id: &str) -> Option<ParsedNodeJson> {
    let url = Url::parse(line).ok()?;
    let host = clean_url_host(&url)?;
    let port = url.port().unwrap_or(443);
    let q = query_map(&url);
    let mut node = ParsedNodeJson::base(
        group_id,
        "trojan",
        fragment_or_default(&url, &host, port),
        host,
        port,
    );
    node.password = match url.password() {
        Some(p) => format!("{}:{p}", url_decode(url.username())),
        None => url_decode(url.username()),
    };
    node.transport = normalize_transport(q.get("type").map(String::as_str));
    node.path = q.get("path").cloned().unwrap_or_default();
    node.host = q.get("host").cloned().unwrap_or_default();
    node.service_name = q
        .get("serviceName")
        .or_else(|| q.get("service_name"))
        .cloned()
        .unwrap_or_default();
    apply_common_query_tls(&mut node, &q, "tls");
    if node.sni.is_empty() && node.tls != "none" {
        node.sni = node.server.clone();
    }
    Some(node)
}

fn parse_ss_uri(line: &str, group_id: &str) -> Option<ParsedNodeJson> {
    let body_and_frag = line.get(5..)?; // after "ss://"
    let (before_frag, raw_frag) = match body_and_frag.split_once('#') {
        Some((b, f)) => (b, Some(url_decode(f).trim().to_string())),
        None => (body_and_frag, None),
    };
    let (main_part, query_part) = match before_frag.split_once('?') {
        Some((m, q)) => (m, Some(q)),
        None => (before_frag, None),
    };

    let (method, password, server, port) = if let Some((userinfo, hostport)) = main_part.rsplit_once('@') {
        let decoded_user = url_decode(userinfo);
        let (m, p) = if let Some((m, p)) = decoded_user.split_once(':') {
            (m.to_string(), p.to_string())
        } else {
            let bytes = decode_base64_flexible(&decoded_user)?;
            let s = String::from_utf8_lossy(&bytes);
            let (m, p) = s.split_once(':')?;
            (m.to_string(), p.to_string())
        };
        let hp_url = Url::parse(&format!("http://{}", hostport.trim_end_matches('/'))).ok()?;
        let srv = clean_url_host(&hp_url)?;
        let prt = hp_url.port()?;
        (m, p, srv, prt)
    } else {
        let bytes = decode_base64_flexible(main_part.trim_end_matches('/'))?;
        let s = String::from_utf8_lossy(&bytes);
        let (creds, hostport) = s.rsplit_once('@')?;
        let (m, p) = creds.split_once(':')?;
        let hp_url = Url::parse(&format!("http://{hostport}")).ok()?;
        let srv = clean_url_host(&hp_url)?;
        let prt = hp_url.port()?;
        (m.to_string(), p.to_string(), srv, prt)
    };

    let name = raw_frag
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| format!("{server}:{port}"));
    let mut node = ParsedNodeJson::base(group_id, "shadowsocks", name, server, port);
    node.method = method;
    node.password = password;

    if let Some(qs) = query_part {
        if let Ok(dummy) = Url::parse(&format!("http://x?{qs}")) {
            let q = query_map(&dummy);
            if let Some(plug) = q.get("plugin") {
                if let Some((pname, popts)) = plug.split_once(';') {
                    node.plugin = pname.to_string();
                    node.plugin_opts = popts.to_string();
                } else {
                    node.plugin = plug.clone();
                }
            }
        }
    }
    Some(node)
}

fn parse_hy2_uri(line: &str, group_id: &str) -> Option<ParsedNodeJson> {
    let url = Url::parse(line).ok()?;
    let host = clean_url_host(&url)?;
    let port = url.port().unwrap_or(443);
    let q = query_map(&url);
    let mut node = ParsedNodeJson::base(
        group_id,
        "hysteria2",
        fragment_or_default(&url, &host, port),
        host,
        port,
    );
    node.password = match url.password() {
        Some(p) => format!("{}:{p}", url_decode(url.username())),
        None => url_decode(url.username()),
    };
    node.obfs_type = q.get("obfs").cloned().unwrap_or_default();
    node.obfs_password = q.get("obfs-password").cloned().unwrap_or_default();
    node.server_ports = q
        .get("mport")
        .or_else(|| q.get("ports"))
        .cloned()
        .unwrap_or_default();
    node.hop_interval_sec = q
        .get("hop-interval")
        .or_else(|| q.get("hop_interval"))
        .and_then(|s| parse_duration_sec(s));
    node.up_mbps = q
        .get("upmbps")
        .or_else(|| q.get("up"))
        .and_then(|s| s.parse::<i32>().ok());
    node.down_mbps = q
        .get("downmbps")
        .or_else(|| q.get("down"))
        .and_then(|s| s.parse::<i32>().ok());
    apply_common_query_tls(&mut node, &q, "tls");
    if node.sni.is_empty() {
        node.sni = node.server.clone();
    }
    Some(node)
}

fn parse_tuic_uri(line: &str, group_id: &str) -> Option<ParsedNodeJson> {
    let url = Url::parse(line).ok()?;
    let host = clean_url_host(&url)?;
    let port = url.port().unwrap_or(443);
    let q = query_map(&url);
    let mut node = ParsedNodeJson::base(
        group_id,
        "tuic",
        fragment_or_default(&url, &host, port),
        host,
        port,
    );
    node.uuid = url_decode(url.username());
    node.password = url.password().map(url_decode).unwrap_or_default();
    node.congestion_control = q
        .get("congestion_control")
        .or_else(|| q.get("cc"))
        .cloned()
        .unwrap_or_else(|| "bbr".to_string());
    node.udp_relay_mode = q
        .get("udp_relay_mode")
        .cloned()
        .unwrap_or_else(|| "native".to_string());
    apply_common_query_tls(&mut node, &q, "tls");
    if node.sni.is_empty() {
        node.sni = node.server.clone();
    }
    Some(node)
}

fn parse_anytls_uri(line: &str, group_id: &str) -> Option<ParsedNodeJson> {
    let url = Url::parse(line).ok()?;
    let host = clean_url_host(&url)?;
    let port = url.port().unwrap_or(443);
    let q = query_map(&url);
    let mut node = ParsedNodeJson::base(
        group_id,
        "anytls",
        fragment_or_default(&url, &host, port),
        host,
        port,
    );
    node.password = match url.password() {
        Some(p) => format!("{}:{p}", url_decode(url.username())),
        None => url_decode(url.username()),
    };
    node.idle_session_check_interval = q
        .get("idle_session_check_interval")
        .and_then(|s| parse_duration_sec(s));
    node.idle_session_timeout = q
        .get("idle_session_timeout")
        .and_then(|s| parse_duration_sec(s));
    node.min_idle_session = q
        .get("min_idle_session")
        .and_then(|s| s.parse::<i32>().ok());
    apply_common_query_tls(&mut node, &q, "tls");
    if node.sni.is_empty() {
        node.sni = node.server.clone();
    }
    Some(node)
}

fn parse_tsubasa_uri(line: &str, group_id: &str) -> Option<ParsedNodeJson> {
    let url = Url::parse(line).ok()?;
    let host = clean_url_host(&url)?;
    let port = url.port().unwrap_or(15300);
    let q = query_map(&url);
    let mut node = ParsedNodeJson::base(
        group_id,
        "tsubasa",
        fragment_or_default(&url, &host, port),
        host,
        port,
    );
    let user_pw = match url.password() {
        Some(p) => format!("{}:{p}", url_decode(url.username())),
        None => url_decode(url.username()),
    };
    node.password = if user_pw.is_empty() {
        q.get("password")
            .or_else(|| q.get("psk"))
            .or_else(|| q.get("key"))
            .cloned()
            .unwrap_or_default()
    } else {
        user_pw
    };
    node.tsubasa_fec = q
        .get("fec")
        .map(|s| !matches!(s.trim().to_ascii_lowercase().as_str(), "0" | "false" | "off"))
        .unwrap_or(true);
    node.tsubasa_obfs = is_truthy(q.get("obfs").map(String::as_str));
    let raw_look = q.get("look").map(|s| s.trim().to_ascii_lowercase()).unwrap_or_default();
    node.tsubasa_look = if raw_look == "none" {
        String::new()
    } else if !raw_look.is_empty() {
        raw_look
    } else if node.tsubasa_obfs {
        String::new()
    } else {
        "quic".to_string()
    };
    node.tsubasa_look_name = q
        .get("look-name")
        .or_else(|| q.get("look_name"))
        .or_else(|| q.get("sni"))
        .cloned()
        .unwrap_or_default();
    node.tsubasa_paths = q
        .get("paths")
        .and_then(|s| s.parse::<i32>().ok())
        .unwrap_or(4)
        .clamp(1, 16);
    Some(node)
}

fn parse_wg_uri(line: &str, group_id: &str) -> Option<ParsedNodeJson> {
    let url = Url::parse(line).ok()?;
    let host = clean_url_host(&url)?;
    let port = url.port().unwrap_or(51820);
    let q = query_map(&url);
    let mut node = ParsedNodeJson::base(
        group_id,
        "wireguard",
        fragment_or_default(&url, &host, port),
        host,
        port,
    );
    let user_key = url_decode(url.username());
    node.wg_private_key = if user_key.is_empty() {
        q.get("privateKey")
            .or_else(|| q.get("private_key"))
            .cloned()
            .unwrap_or_default()
    } else {
        user_key
    };
    node.wg_public_key = q
        .get("publicKey")
        .or_else(|| q.get("public_key"))
        .cloned()
        .unwrap_or_default();
    node.wg_pre_shared_key = q
        .get("presharedKey")
        .or_else(|| q.get("pre_shared_key"))
        .or_else(|| q.get("psk"))
        .cloned()
        .unwrap_or_default();
    node.wg_local_addresses = split_csv(q.get("address").or_else(|| q.get("ip")));
    if node.wg_local_addresses.is_empty() {
        node.wg_local_addresses.push("172.16.0.2/32".to_string());
    }
    if let Some(res) = q.get("reserved") {
        node.wg_reserved = parse_wg_reserved_str(res);
    }
    node.wg_mtu = q.get("mtu").and_then(|s| s.parse::<i32>().ok());
    Some(node)
}

fn parse_socks_http_uri(
    line: &str,
    group_id: &str,
    proto: &'static str,
    is_https: bool,
) -> Option<ParsedNodeJson> {
    let url = Url::parse(line).ok()?;
    let host = clean_url_host(&url)?;
    let port = url.port().unwrap_or(if is_https { 443 } else { 1080 });
    let mut node = ParsedNodeJson::base(
        group_id,
        proto,
        fragment_or_default(&url, &host, port),
        host,
        port,
    );
    if url.password().is_some() {
        node.username = url_decode(url.username());
        node.password = url.password().map(url_decode).unwrap_or_default();
    } else if !url.username().is_empty() {
        let u = url_decode(url.username());
        if let Some(decoded) = decode_base64_flexible(&u) {
            let s = String::from_utf8_lossy(&decoded);
            if let Some((usr, pw)) = s.split_once(':') {
                node.username = usr.to_string();
                node.password = pw.to_string();
            } else {
                node.username = u;
            }
        } else {
            node.username = u;
        }
    }
    if is_https {
        node.tls = "tls";
        node.sni = node.server.clone();
    }
    Some(node)
}

// ==================== Clash / Mihomo YAML Fast Parser ====================

fn yaml_str(m: &serde_yaml::Mapping, key: &str) -> Option<String> {
    match m.get(YamlValue::String(key.to_string()))? {
        YamlValue::String(s) => {
            let t = s.trim();
            if t.is_empty() {
                None
            } else {
                Some(t.to_string())
            }
        }
        YamlValue::Number(n) => Some(n.to_string()),
        YamlValue::Bool(b) => Some(b.to_string()),
        _ => None,
    }
}

fn yaml_bool(m: &serde_yaml::Mapping, key: &str) -> Option<bool> {
    match m.get(YamlValue::String(key.to_string()))? {
        YamlValue::Bool(b) => Some(*b),
        YamlValue::String(s) => Some(matches!(
            s.trim().to_ascii_lowercase().as_str(),
            "true" | "1" | "yes"
        )),
        _ => None,
    }
}

fn yaml_i32(m: &serde_yaml::Mapping, key: &str) -> Option<i32> {
    match m.get(YamlValue::String(key.to_string()))? {
        YamlValue::Number(n) => n.as_i64().map(|v| v as i32),
        YamlValue::String(s) => s.trim().parse::<i32>().ok(),
        _ => None,
    }
}

fn parse_clash_yaml(text: &str, group_id: &str) -> Option<(Vec<ParsedNodeJson>, bool)> {
    let doc: YamlValue = serde_yaml::from_str(text).ok()?;
    let root = doc.as_mapping()?;

    let get_any = |keys: &[&str]| -> Option<&YamlValue> {
        for &k in keys {
            if let Some(v) = root.get(YamlValue::String(k.to_string())) {
                return Some(v);
            }
        }
        None
    };

    let has_groups = get_any(&["proxy-groups", "Proxy Group", "proxy_groups"])
        .and_then(YamlValue::as_sequence)
        .is_some_and(|s| !s.is_empty());
    let has_rules = get_any(&["rules", "Rule"])
        .and_then(YamlValue::as_sequence)
        .is_some_and(|s| !s.is_empty());
    let has_providers = get_any(&["proxy-providers", "proxy_providers"])
        .and_then(YamlValue::as_mapping)
        .is_some_and(|m| !m.is_empty());

    let Some(raw_proxies) = get_any(&["proxies", "Proxies", "Proxy"]).and_then(YamlValue::as_sequence) else {
        if has_groups || has_rules || has_providers {
            return Some((Vec::new(), true));
        }
        return None;
    };

    let mut nodes = Vec::with_capacity(raw_proxies.len());
    for item in raw_proxies {
        let Some(m) = item.as_mapping() else {
            continue;
        };
        if let Some(node) = parse_clash_proxy_map(m, group_id) {
            nodes.push(node);
        }
    }
    Some((nodes, has_groups || has_rules))
}

fn parse_clash_proxy_map(m: &serde_yaml::Mapping, group_id: &str) -> Option<ParsedNodeJson> {
    let type_str = yaml_str(m, "type")?.to_ascii_lowercase();
    let protocol: &'static str = match type_str.as_str() {
        "vless" => "vless",
        "vmess" => "vmess",
        "trojan" => "trojan",
        "ss" | "shadowsocks" => "shadowsocks",
        "hysteria2" | "hy2" => "hysteria2",
        "tuic" => "tuic",
        "anytls" | "any_tls" => "anytls",
        "tsubasa" | "tsubasa-tun" | "tsubasa_tun" => "tsubasa",
        "wireguard" | "wg" => "wireguard",
        "socks5" | "socks" => "socks",
        "http" | "https" => "http",
        _ => return None,
    };

    let first_peer = m
        .get(YamlValue::String("peers".to_string()))
        .and_then(YamlValue::as_sequence)
        .and_then(|s| s.first())
        .and_then(YamlValue::as_mapping);

    let server = yaml_str(m, "server").or_else(|| first_peer.and_then(|p| yaml_str(p, "server")))?;
    let default_port = if protocol == "wireguard" {
        51820
    } else if protocol == "tsubasa" {
        15300
    } else {
        0
    };
    let port_i = yaml_i32(m, "port")
        .or_else(|| first_peer.and_then(|p| yaml_i32(p, "port")))
        .unwrap_or(default_port);
    if port_i <= 0 || port_i > 65535 {
        return None;
    }
    let port = port_i as u16;
    let name = yaml_str(m, "name").unwrap_or_else(|| format!("{server}:{port}"));

    let mut node = ParsedNodeJson::base(group_id, protocol, name, server, port);
    node.uuid = yaml_str(m, "uuid").unwrap_or_default();
    node.password = yaml_str(m, "password").unwrap_or_default();
    node.username = yaml_str(m, "username").unwrap_or_default();
    node.method = yaml_str(m, "cipher").unwrap_or_default();
    node.flow = yaml_str(m, "flow").unwrap_or_default();
    node.alter_id = yaml_i32(m, "alterId").unwrap_or(0);
    node.transport = normalize_transport(yaml_str(m, "network").as_deref());

    if let Some(ws) = m
        .get(YamlValue::String("ws-opts".to_string()))
        .and_then(YamlValue::as_mapping)
    {
        node.path = yaml_str(ws, "path").unwrap_or_default();
        if let Some(hdrs) = ws
            .get(YamlValue::String("headers".to_string()))
            .and_then(YamlValue::as_mapping)
        {
            for (k, v) in hdrs {
                if let (Some(ks), Some(vs)) = (k.as_str(), v.as_str()) {
                    node.headers.insert(ks.to_string(), vs.to_string());
                    if ks.eq_ignore_ascii_case("host") {
                        node.host = vs.to_string();
                    }
                }
            }
        }
    }
    if let Some(grpc) = m
        .get(YamlValue::String("grpc-opts".to_string()))
        .and_then(YamlValue::as_mapping)
    {
        node.service_name = yaml_str(grpc, "grpc-service-name").unwrap_or_default();
    }
    if let Some(h2) = m
        .get(YamlValue::String("h2-opts".to_string()))
        .and_then(YamlValue::as_mapping)
    {
        if let Some(p) = yaml_str(h2, "path") {
            node.path = p;
        }
        if let Some(h_val) = h2.get(YamlValue::String("host".to_string())) {
            match h_val {
                YamlValue::Sequence(seq) => {
                    if let Some(first) = seq.first().and_then(YamlValue::as_str) {
                        node.host = first.to_string();
                    }
                }
                YamlValue::String(s) => node.host = s.clone(),
                _ => {}
            }
        }
    }

    if let Some(ro) = m
        .get(YamlValue::String("reality-opts".to_string()))
        .and_then(YamlValue::as_mapping)
    {
        node.reality_public_key = yaml_str(ro, "public-key").unwrap_or_default();
        node.reality_short_id = yaml_str(ro, "short-id").unwrap_or_default();
    }

    if !node.reality_public_key.is_empty() {
        node.tls = "reality";
    } else if yaml_bool(m, "tls") == Some(true)
        || matches!(protocol, "trojan" | "hysteria2" | "tuic" | "anytls")
        || type_str == "https"
    {
        node.tls = "tls";
    }

    node.sni = yaml_str(m, "servername")
        .or_else(|| yaml_str(m, "sni"))
        .unwrap_or_else(|| {
            if node.tls != "none" {
                node.server.clone()
            } else {
                String::new()
            }
        });

    if let Some(alpn_val) = m.get(YamlValue::String("alpn".to_string())) {
        match alpn_val {
            YamlValue::Sequence(seq) => {
                node.alpn = seq
                    .iter()
                    .filter_map(|v| v.as_str())
                    .map(|s| s.trim().to_string())
                    .filter(|s| !s.is_empty())
                    .collect();
            }
            YamlValue::String(s) => {
                node.alpn = split_csv(Some(s));
            }
            _ => {}
        }
    }

    let fp = yaml_str(m, "client-fingerprint").unwrap_or_default();
    if !fp.eq_ignore_ascii_case("none") {
        node.fingerprint = fp;
    }
    node.allow_insecure = yaml_bool(m, "skip-cert-verify") == Some(true);
    node.up_mbps = yaml_str(m, "up").and_then(|s| parse_bandwidth_mbps(&s));
    node.down_mbps = yaml_str(m, "down").and_then(|s| parse_bandwidth_mbps(&s));
    node.obfs_type = yaml_str(m, "obfs").unwrap_or_default();
    node.obfs_password = yaml_str(m, "obfs-password").unwrap_or_default();
    node.server_ports = yaml_str(m, "ports").unwrap_or_default();
    node.hop_interval_sec = yaml_str(m, "hop-interval")
        .or_else(|| yaml_str(m, "hop_interval"))
        .or_else(|| yaml_str(m, "hop"))
        .and_then(|s| parse_duration_sec(&s));
    node.congestion_control = yaml_str(m, "congestion-controller").unwrap_or_else(|| "bbr".to_string());
    node.udp_relay_mode = yaml_str(m, "udp-relay-mode").unwrap_or_else(|| "native".to_string());
    node.idle_session_check_interval = yaml_str(m, "idle-session-check-interval")
        .or_else(|| yaml_str(m, "idle_session_check_interval"))
        .and_then(|s| parse_duration_sec(&s));
    node.idle_session_timeout = yaml_str(m, "idle-session-timeout")
        .or_else(|| yaml_str(m, "idle_session_timeout"))
        .and_then(|s| parse_duration_sec(&s));
    node.min_idle_session =
        yaml_i32(m, "min-idle-session").or_else(|| yaml_i32(m, "min_idle_session"));
    node.plugin = yaml_str(m, "plugin").unwrap_or_default();

    if protocol == "wireguard" {
        node.wg_private_key = yaml_str(m, "private-key")
            .or_else(|| yaml_str(m, "private_key"))
            .unwrap_or_default();
        node.wg_public_key = yaml_str(m, "public-key")
            .or_else(|| yaml_str(m, "public_key"))
            .or_else(|| first_peer.and_then(|p| yaml_str(p, "public-key")))
            .unwrap_or_default();
        node.wg_pre_shared_key = yaml_str(m, "pre-shared-key")
            .or_else(|| yaml_str(m, "preshared-key"))
            .or_else(|| first_peer.and_then(|p| yaml_str(p, "pre-shared-key")))
            .unwrap_or_default();
        if let Some(ip4) = yaml_str(m, "ip") {
            node.wg_local_addresses.push(if ip4.contains('/') {
                ip4
            } else {
                format!("{ip4}/32")
            });
        }
        if let Some(ip6) = yaml_str(m, "ipv6") {
            node.wg_local_addresses.push(if ip6.contains('/') {
                ip6
            } else {
                format!("{ip6}/128")
            });
        }
        if node.wg_local_addresses.is_empty() {
            node.wg_local_addresses.push("172.16.0.2/32".to_string());
        }
        node.wg_mtu = yaml_i32(m, "mtu");
    }

    if protocol == "tsubasa" {
        node.tsubasa_fec = yaml_bool(m, "fec") != Some(false);
        node.tsubasa_obfs = yaml_bool(m, "obfs") == Some(true);
        let raw_look = yaml_str(m, "look")
            .map(|s| s.to_ascii_lowercase())
            .unwrap_or_default();
        node.tsubasa_look = if raw_look == "none" {
            String::new()
        } else if !raw_look.is_empty() {
            raw_look
        } else if node.tsubasa_obfs {
            String::new()
        } else {
            "quic".to_string()
        };
        node.tsubasa_look_name = yaml_str(m, "look-name")
            .or_else(|| yaml_str(m, "look_name"))
            .or_else(|| yaml_str(m, "sni"))
            .unwrap_or_default();
        node.tsubasa_paths = yaml_i32(m, "paths").unwrap_or(4).clamp(1, 16);
    }

    node.tls_fragment = yaml_bool(m, "tls-fragment") == Some(true)
        || yaml_bool(m, "tls_fragment") == Some(true)
        || yaml_bool(m, "fragment") == Some(true);
    node.tls_record_fragment = yaml_bool(m, "tls-record-fragment") == Some(true)
        || yaml_bool(m, "tls_record_fragment") == Some(true)
        || yaml_bool(m, "record-fragment") == Some(true);
    if let Some(ech) = m
        .get(YamlValue::String("ech-opts".to_string()))
        .or_else(|| m.get(YamlValue::String("ech_opts".to_string())))
        .and_then(YamlValue::as_mapping)
    {
        node.ech_enabled =
            yaml_bool(ech, "enable") == Some(true) || yaml_bool(ech, "enabled") == Some(true);
        node.ech_config = yaml_str(ech, "config")
            .or_else(|| yaml_str(ech, "query-server-name"))
            .or_else(|| yaml_str(ech, "query_server_name"))
            .unwrap_or_default();
    } else if yaml_bool(m, "ech") == Some(true) {
        node.ech_enabled = true;
    }

    Some(node)
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SubscriptionParseEnvelope {
    pub raw_format: &'static str,
    pub is_full_profile_capable: bool,
    pub nodes: Vec<ParsedNodeJson>,
}

fn floor_char_boundary(s: &str, max_bytes: usize) -> usize {
    let mut i = max_bytes.min(s.len());
    while i > 0 && !s.is_char_boundary(i) {
        i -= 1;
    }
    i
}

pub fn parse_subscription_to_json(raw_text: &str, group_id: &str) -> Option<String> {
    let content = raw_text.trim_start_matches('\u{FEFF}').trim();
    if content.is_empty() || content.starts_with('{') {
        // Defer raw sing-box JSON configs to Dart `SingBoxJsonParser`
        return None;
    }

    // 1. Clash / Mihomo YAML
    let head_end = floor_char_boundary(content, 4096);
    let lower_head = content[..head_end].to_ascii_lowercase();
    if lower_head.contains("proxies:")
        || lower_head.contains("\"proxies\":")
        || lower_head.contains("proxy-groups:")
        || lower_head.contains("proxy-providers:")
    {
        if let Some((nodes, is_full)) = parse_clash_yaml(content, group_id) {
            if !nodes.is_empty() || is_full {
                let env = SubscriptionParseEnvelope {
                    raw_format: "clashYaml",
                    is_full_profile_capable: is_full,
                    nodes,
                };
                return serde_json::to_string(&env).ok();
            }
        }
    }

    // 2. Direct Share URI lines
    let direct_nodes: Vec<ParsedNodeJson> = content
        .lines()
        .filter_map(|l| parse_share_uri_line(l, group_id))
        .collect();
    if !direct_nodes.is_empty() {
        let env = SubscriptionParseEnvelope {
            raw_format: "none",
            is_full_profile_capable: false,
            nodes: direct_nodes,
        };
        return serde_json::to_string(&env).ok();
    }

    // 3. Flexible Base64 URI bundle
    if let Some(decoded_bytes) = decode_base64_flexible(content) {
        if let Ok(decoded_str) = std::str::from_utf8(&decoded_bytes) {
            let b64_nodes: Vec<ParsedNodeJson> = decoded_str
                .lines()
                .filter_map(|l| parse_share_uri_line(l, group_id))
                .collect();
            if !b64_nodes.is_empty() {
                let env = SubscriptionParseEnvelope {
                    raw_format: "none",
                    is_full_profile_capable: false,
                    nodes: b64_nodes,
                };
                return serde_json::to_string(&env).ok();
            }
        }
    }

    None
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_vless_tsubasa_and_base64_bundles() {
        let bundle = concat!(
            "vless://11111111-2222-3333-4444-555555555555@hk.example.com:443?security=reality&pbk=PUBKEY&sid=abcd&type=tcp&flow=xtls-rprx-vision#HK%20Node\n",
            "tsubasa://secretpsk@jp.example.com:15300?fec=1&look=quic&look-name=www.cloudflare.com&paths=4#JP%20Tsubasa\n",
            "hy2://pw123@us.example.com:8443?sni=us.example.com&obfs=salamander&obfs-password=opw#US%20Hy2\n"
        );
        let b64 = URL_SAFE_NO_PAD.encode(bundle.as_bytes());
        let json = parse_subscription_to_json(&b64, "g1").expect("parsed json");
        let val: JsonValue = serde_json::from_str(&json).expect("valid json");
        let nodes = val["nodes"].as_array().expect("nodes array");
        assert_eq!(nodes.len(), 3);
        assert_eq!(nodes[0]["protocol"], "vless");
        assert_eq!(nodes[0]["tls"], "reality");
        assert_eq!(nodes[0]["name"], "HK Node");
        assert_eq!(nodes[1]["protocol"], "tsubasa");
        assert_eq!(nodes[1]["tsubasaPaths"], 4);
        assert_eq!(nodes[2]["protocol"], "hysteria2");
    }

    #[test]
    fn parses_clash_yaml_proxies() {
        let yaml = r#"
proxies:
  - name: SG-Reality
    type: vless
    server: sg.example.com
    port: 443
    uuid: aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee
    tls: true
    servername: www.microsoft.com
    reality-opts:
      public-key: TEST_PBK
      short-id: 1a2b
proxy-groups:
  - name: PROXY
    type: select
    proxies: [SG-Reality]
rules:
  - MATCH,PROXY
"#;
        let json = parse_subscription_to_json(yaml, "g2").expect("clash json");
        let val: JsonValue = serde_json::from_str(&json).expect("valid json");
        assert_eq!(val["rawFormat"], "clashYaml");
        assert_eq!(val["isFullProfileCapable"], true);
        assert_eq!(val["nodes"][0]["realityPublicKey"], "TEST_PBK");
    }

    #[test]
    fn handles_multibyte_utf8_characters_crossing_4096_byte_header_boundary() {
        for pad_len in 4090..=4098 {
            let mut yaml = String::from("proxies:\n  - name: \"");
            while yaml.len() < pad_len {
                yaml.push('a');
            }
            // Insert 3-byte UTF-8 CJK character straddling byte 4096
            yaml.push('\u{5BBD}');
            yaml.push_str("\"\n    type: trojan\n    server: hk.example.com\n    port: 443\n    password: pw\n");
            let json = parse_subscription_to_json(&yaml, "g_utf8").expect("utf8 boundary yaml");
            let val: JsonValue = serde_json::from_str(&json).expect("valid json");
            assert_eq!(val["rawFormat"], "clashYaml");
            assert_eq!(val["nodes"].as_array().unwrap().len(), 1);
        }
    }
}
