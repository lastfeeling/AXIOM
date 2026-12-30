//! High-frequency telemetry root-domain normalizer and process/package cleaner.

use std::net::IpAddr;

const MULTI_PART_TLDS: &[&str] = &[
    "com.cn", "net.cn", "org.cn", "gov.cn", "edu.cn", "co.jp", "co.uk", "com.hk", "com.tw",
    "co.kr", "com.au", "com.sg",
];

pub fn normalize_root_domain(host: &str, fallback_ip: &str) -> String {
    let h = host.trim().trim_end_matches('.').to_ascii_lowercase();
    if h.is_empty() {
        return fallback_ip.trim().to_string();
    }
    if h.parse::<IpAddr>().is_ok() {
        return h;
    }
    let parts: Vec<&str> = h.split('.').filter(|s| !s.is_empty()).collect();
    if parts.len() <= 2 {
        return h;
    }
    let last_two = format!("{}.{}", parts[parts.len() - 2], parts[parts.len() - 1]);
    if MULTI_PART_TLDS.contains(&last_two.as_str()) && parts.len() >= 3 {
        return format!("{}.{last_two}", parts[parts.len() - 3]);
    }
    last_two
}

pub fn normalize_process_or_app(raw: &str) -> String {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return String::new();
    }
    if !trimmed.contains('/') && !trimmed.contains('\\') && trimmed.ends_with(')') {
        if let Some(open_idx) = trimmed.find(" (") {
            if open_idx > 0 {
                let head = trimmed[..open_idx].trim();
                if !head.is_empty() {
                    return head.to_string();
                }
            }
        }
    }
    trimmed.to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn normalizes_root_domains_and_android_packages() {
        assert_eq!(normalize_root_domain("api.openai.com", ""), "openai.com");
        assert_eq!(
            normalize_root_domain("upos-sz-mirrorcos.bilivideo.com.cn", ""),
            "bilivideo.com.cn"
        );
        assert_eq!(normalize_root_domain("223.5.5.5", ""), "223.5.5.5");
        assert_eq!(normalize_root_domain("", "1.1.1.1"), "1.1.1.1");
        assert_eq!(
            normalize_process_or_app("com.tencent.mm (com.tencent.mm)"),
            "com.tencent.mm"
        );
        assert_eq!(
            normalize_process_or_app("C:\\Program Files (x86)\\App\\a.exe"),
            "C:\\Program Files (x86)\\App\\a.exe"
        );
    }
}
