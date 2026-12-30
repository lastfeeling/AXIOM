//! Pure-Rust validation and protocol helpers for `AXIOMTunService` named-pipe IPC
//! and UWP AppContainer Loopback Exemption parsing (unit-tested across all platforms).

use serde::Serialize;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum TunPipeCommand {
    Ping,
    Stop,
    Start {
        config_path: String,
        work_dir: String,
    },
    Unknown,
}

pub fn parse_tun_pipe_command(raw_line: &str) -> TunPipeCommand {
    let line = raw_line.trim_end_matches(['\r', '\n']);
    if line == "PING" {
        return TunPipeCommand::Ping;
    }
    if line == "STOP" {
        return TunPipeCommand::Stop;
    }
    if let Some(rest) = line.strip_prefix("START\t") {
        let (cfg, dir) = match rest.split_once('\t') {
            Some((c, d)) => (c.to_string(), d.to_string()),
            None => (rest.to_string(), String::new()),
        };
        return TunPipeCommand::Start {
            config_path: cfg,
            work_dir: dir,
        };
    }
    TunPipeCommand::Unknown
}

/// Validates that a `START` request does not contain quote injection or non-JSON config targets.
pub fn is_safe_service_config_request(config_path: &str, work_dir: &str) -> bool {
    if config_path.is_empty() || config_path.contains('"') || work_dir.contains('"') {
        return false;
    }
    if config_path.contains('\0') || work_dir.contains('\0') {
        return false;
    }
    config_path.to_ascii_lowercase().ends_with(".json")
}

/// Validates a Windows AppContainer SID passed to `CheckNetIsolation.exe`.
pub fn is_safe_uwp_sid(sid: &str) -> bool {
    let s = sid.trim();
    if s.is_empty() || s.len() > 180 {
        return false;
    }
    s.chars()
        .all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_' || c == '.')
}

#[derive(Debug, Clone, Serialize, PartialEq, Eq)]
pub struct UwpAppEntry {
    pub sid: String,
    #[serde(rename = "displayName")]
    pub display_name: String,
    #[serde(rename = "packageFamily")]
    pub package_family: String,
    pub exempt: bool,
}

/// Filters framework runtime containers (`Microsoft.VCLibs.*`, etc.) and normalizes MRT `@{...}` names.
pub fn build_uwp_entry(
    sid: &str,
    raw_display_name: &str,
    moniker: &str,
    exempt_output_lower: &str,
) -> Option<UwpAppEntry> {
    let sid_t = sid.trim();
    let mon_t = moniker.trim();
    let mut disp_t = raw_display_name.trim().to_string();

    if sid_t.is_empty() || (mon_t.is_empty() && disp_t.is_empty()) {
        return None;
    }
    if mon_t.starts_with("Microsoft.VCLibs.")
        || mon_t.starts_with("Microsoft.NET.Native.")
        || mon_t.starts_with("Microsoft.UI.Xaml.")
    {
        return None;
    }

    if disp_t.is_empty() || disp_t.starts_with('@') {
        if mon_t.is_empty() {
            return None;
        }
        disp_t = match mon_t.split_once('_') {
            Some((prefix, _)) if !prefix.is_empty() => prefix.to_string(),
            _ => mon_t.to_string(),
        };
    }

    let sid_low = sid_t.to_ascii_lowercase();
    let mon_low = mon_t.to_ascii_lowercase();
    let is_exempt = (!sid_low.is_empty() && exempt_output_lower.contains(&sid_low))
        || (!mon_low.is_empty() && exempt_output_lower.contains(&mon_low));

    Some(UwpAppEntry {
        sid: sid_t.to_string(),
        display_name: disp_t,
        package_family: if mon_t.is_empty() {
            sid_t.to_string()
        } else {
            mon_t.to_string()
        },
        exempt: is_exempt,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_pipe_commands_and_rejects_injection() {
        assert_eq!(parse_tun_pipe_command("PING\r\n"), TunPipeCommand::Ping);
        assert_eq!(parse_tun_pipe_command("STOP\n"), TunPipeCommand::Stop);
        assert_eq!(
            parse_tun_pipe_command("START\tD:\\AXIOM\\runtime\\config.json\tD:\\AXIOM\\runtime\n"),
            TunPipeCommand::Start {
                config_path: "D:\\AXIOM\\runtime\\config.json".to_string(),
                work_dir: "D:\\AXIOM\\runtime".to_string(),
            }
        );
        assert!(is_safe_service_config_request(
            "D:\\AXIOM\\runtime\\config.json",
            "D:\\AXIOM\\runtime"
        ));
        assert!(!is_safe_service_config_request(
            "D:\\AXIOM\\config.json\" --evil",
            ""
        ));
        assert!(!is_safe_service_config_request("D:\\AXIOM\\evil.exe", ""));
        assert!(is_safe_uwp_sid("S-1-15-2-12345-67890"));
        assert!(!is_safe_uwp_sid("S-1-15-2 && calc.exe"));
    }

    #[test]
    fn filters_and_normalizes_uwp_entries() {
        assert!(build_uwp_entry(
            "S-1-15-2-1",
            "@{Microsoft.VCLibs}",
            "Microsoft.VCLibs.140.00_8wekyb3d8bbwe",
            ""
        )
        .is_none());

        let entry = build_uwp_entry(
            "S-1-15-2-99",
            "@{Microsoft.WindowsStore_123}",
            "Microsoft.WindowsStore_8wekyb3d8bbwe",
            "loopback exempt: s-1-15-2-99",
        )
        .expect("store entry");
        assert_eq!(entry.display_name, "Microsoft.WindowsStore");
        assert!(entry.exempt);
    }
}
