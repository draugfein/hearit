#!/usr/bin/env python3
"""Backend helper for the HearIt KDE Plasma audio loopback widget.

Uses `pactl` (works natively on both PipeWire's pipewire-pulse and PulseAudio)
to list audio input sources, output sinks, and manage `module-loopback`
instances. Always outputs a single JSON object to stdout.
"""

import argparse
import json
import re
import subprocess
import sys
from typing import Any, Dict, List, Optional


def run_pactl(args: List[str]) -> subprocess.CompletedProcess:
    return subprocess.run(
        ["pactl", *args],
        capture_output=True,
        text=True,
        timeout=5,
    )


def get_default_devices() -> Dict[str, str]:
    result = {"default_sink": "", "default_source": ""}
    proc = run_pactl(["info"])
    if proc.returncode != 0:
        return result
    for line in proc.stdout.splitlines():
        if line.startswith("Default Sink:"):
            result["default_sink"] = line.split(":", 1)[1].strip()
        elif line.startswith("Default Source:"):
            result["default_source"] = line.split(":", 1)[1].strip()
    return result


def get_active_loopbacks() -> Dict[str, List[str]]:
    """Return mapping of source_name -> list of module IDs for active module-loopback."""
    loopbacks: Dict[str, List[str]] = {}
    proc = run_pactl(["list", "short", "modules"])
    if proc.returncode != 0:
        return loopbacks

    for line in proc.stdout.splitlines():
        parts = line.split("\t")
        if len(parts) < 2:
            continue
        mod_id = parts[0].strip()
        mod_name = parts[1].strip()
        mod_args = parts[2].strip() if len(parts) > 2 else ""
        if mod_name != "module-loopback":
            continue

        # Parse source=<name> from argument string
        m = re.search(r'(?:^|\s)source=("[^"]+"|\S+)', mod_args)
        source_name = m.group(1).strip('"') if m else "__default__"
        loopbacks.setdefault(source_name, []).append(mod_id)

    return loopbacks


def friendly_source_labels(src: Dict[str, Any]) -> Dict[str, str]:
    props = src.get("properties") or {}
    raw_desc = (src.get("description") or src.get("name") or "").strip()
    node_nick = (props.get("node.nick") or props.get("device.nick") or "").strip()

    active_port_name = src.get("active_port") or ""
    active_port_desc = ""
    for port in src.get("ports") or []:
        if port.get("name") == active_port_name and port.get("description"):
            active_port_desc = port["description"].strip()
            break

    # Prefer informative node_nick when description is generic (e.g. "pid.codes Test PID ...")
    generic_markers = ("pid.codes", "test pid", "unknown", "generic")
    desc_lower = raw_desc.lower()
    if node_nick and any(m in desc_lower for m in generic_markers):
        title = node_nick
        subtitle_parts = [p for p in [active_port_desc, raw_desc] if p and p != title]
    else:
        title = raw_desc
        subtitle_parts = []
        if active_port_desc and active_port_desc.lower() not in desc_lower:
            subtitle_parts.append(active_port_desc)
        if node_nick and node_nick.lower() not in desc_lower and node_nick != active_port_desc:
            subtitle_parts.append(node_nick)

    return {
        "title": title,
        "subtitle": " • ".join(subtitle_parts),
        "port": active_port_desc,
    }


def extract_volume_percent(vol_obj: Any) -> int:
    if not isinstance(vol_obj, dict) or not vol_obj:
        return 100
    # vol_obj can be {"value_percent": "10%"} (base_volume) or {"front-left": {"value_percent": "10%"}, ...}
    if "value_percent" in vol_obj:
        m = re.search(r"(\d+)", str(vol_obj["value_percent"]))
        return int(m.group(1)) if m else 100
    vals = []
    for ch in vol_obj.values():
        if isinstance(ch, dict) and "value_percent" in ch:
            m = re.search(r"(\d+)", str(ch["value_percent"]))
            if m:
                vals.append(int(m.group(1)))
    return round(sum(vals) / len(vals)) if vals else 100


def list_sources(show_monitors: bool, active_loopbacks: Dict[str, List[str]], default_source: str) -> List[Dict[str, Any]]:
    proc = run_pactl(["-f", "json", "list", "sources"])
    if proc.returncode != 0:
        raise RuntimeError(proc.stderr.strip() or "Failed to list audio sources")

    raw_sources = json.loads(proc.stdout)
    sources: List[Dict[str, Any]] = []

    for src in raw_sources:
        name = src.get("name") or ""
        props = src.get("properties") or {}
        is_monitor = bool(src.get("monitor_source")) or props.get("device.class") == "monitor" or name.endswith(".monitor")
        if is_monitor and not show_monitors:
            continue

        labels = friendly_source_labels(src)
        module_ids = active_loopbacks.get(name, [])
        bus = props.get("device.bus") or ""
        vol_pct = extract_volume_percent(src.get("volume"))
        base_vol_pct = extract_volume_percent(src.get("base_volume"))

        sources.append({
            "name": name,
            "title": labels["title"],
            "subtitle": labels["subtitle"],
            "port": labels["port"],
            "state": src.get("state") or "",
            "mute": bool(src.get("mute", False)),
            "volume_percent": vol_pct,
            "base_volume_percent": base_vol_pct,
            "over_base_boost": base_vol_pct <= 50 and vol_pct > base_vol_pct + 15,
            "is_monitor": is_monitor,
            "is_default": name == default_source,
            "bus": bus,
            "active": len(module_ids) > 0,
            "module_ids": module_ids,
        })

    # Sort: active first, then non-monitors before monitors, then alphabetical by title
    sources.sort(key=lambda s: (not s["active"], s["is_monitor"], s["title"].lower()))
    return sources


def list_sinks(default_sink: str) -> List[Dict[str, Any]]:
    proc = run_pactl(["-f", "json", "list", "sinks"])
    if proc.returncode != 0:
        return []

    raw_sinks = json.loads(proc.stdout)
    sinks: List[Dict[str, Any]] = []
    for sink in raw_sinks:
        name = sink.get("name") or ""
        desc = (sink.get("description") or name).strip()
        sinks.append({
            "name": name,
            "title": desc,
            "is_default": name == default_sink,
        })
    sinks.sort(key=lambda s: (not s["is_default"], s["title"].lower()))
    return sinks


def set_source_volume(source_name: str, percent: int) -> None:
    pct = max(0, min(150, int(percent)))
    proc = run_pactl(["set-source-volume", source_name, f"{pct}%"])
    if proc.returncode != 0:
        raise RuntimeError(proc.stderr.strip() or f"Failed to set volume for {source_name}")


def maybe_normalize_gain(source_name: str) -> None:
    """If an analog input has a low 0 dB base_volume (e.g. 10% on Realtek ALC897)
    and is currently boosted near max (>= 85%), reset it to its hardware 0 dB
    base_volume to prevent +60 dB clipping and crackling."""
    proc = run_pactl(["-f", "json", "list", "sources"])
    if proc.returncode != 0:
        return
    try:
        raw_sources = json.loads(proc.stdout)
    except Exception:
        return
    for src in raw_sources:
        if src.get("name") == source_name:
            vol_pct = extract_volume_percent(src.get("volume"))
            base_vol_pct = extract_volume_percent(src.get("base_volume"))
            if base_vol_pct <= 50 and vol_pct >= 85:
                set_source_volume(source_name, base_vol_pct)
            break


def enable_loopback(source_name: str, sink_name: str, latency_msec: int, normalize_gain: bool = False) -> None:
    active = get_active_loopbacks()
    if source_name in active and active[source_name]:
        return

    if normalize_gain:
        maybe_normalize_gain(source_name)

    latency_msec = max(5, min(500, int(latency_msec)))
    cmd = [
        "load-module",
        "module-loopback",
        f"source={source_name}",
        f"latency_msec={latency_msec}",
        "source_dont_move=true",
    ]
    if sink_name:
        cmd.append(f"sink={sink_name}")
        cmd.append("sink_dont_move=true")
    else:
        cmd.append("sink_dont_move=false")

    proc = run_pactl(cmd)
    if proc.returncode != 0:
        raise RuntimeError(proc.stderr.strip() or f"Failed to enable loopback for {source_name}")


def disable_loopback(source_name: str) -> None:
    active = get_active_loopbacks()
    module_ids = active.get(source_name, [])
    errors = []
    for mid in module_ids:
        proc = run_pactl(["unload-module", mid])
        if proc.returncode != 0:
            errors.append(proc.stderr.strip() or f"Failed to unload module {mid}")
    if errors:
        raise RuntimeError("; ".join(errors))


def disable_all_loopbacks() -> None:
    active = get_active_loopbacks()
    errors = []
    for mids in active.values():
        for mid in mids:
            proc = run_pactl(["unload-module", mid])
            if proc.returncode != 0:
                errors.append(proc.stderr.strip() or f"Failed to unload module {mid}")
    if errors:
        raise RuntimeError("; ".join(errors))


def build_status(show_monitors: bool, error: str = "") -> Dict[str, Any]:
    defaults = get_default_devices()
    active_loopbacks = get_active_loopbacks()
    sources = list_sources(show_monitors, active_loopbacks, defaults["default_source"])
    sinks = list_sinks(defaults["default_sink"])
    active_count = sum(1 for s in sources if s["active"])
    total_modules = sum(len(v) for v in active_loopbacks.values())

    return {
        "ok": error == "",
        "error": error,
        "sources": sources,
        "sinks": sinks,
        "default_sink": defaults["default_sink"],
        "default_source": defaults["default_source"],
        "active_count": active_count,
        "total_loopback_modules": total_modules,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description="HearIt audio loopback controller")
    parser.add_argument(
        "action",
        choices=["status", "enable", "disable", "toggle", "disable-all", "set-volume"],
        nargs="?",
        default="status",
    )
    parser.add_argument("source", nargs="?", default="")
    parser.add_argument("--sink", default="")
    parser.add_argument("--latency", type=int, default=30)
    parser.add_argument("--volume", type=int, default=-1)
    parser.add_argument("--normalize-gain", action="store_true")
    parser.add_argument("--show-monitors", action="store_true")
    args = parser.parse_args()

    error = ""
    try:
        if args.action == "enable":
            if not args.source:
                raise RuntimeError("Missing source name")
            enable_loopback(args.source, args.sink, args.latency, normalize_gain=args.normalize_gain)
        elif args.action == "disable":
            if not args.source:
                raise RuntimeError("Missing source name")
            disable_loopback(args.source)
        elif args.action == "toggle":
            if not args.source:
                raise RuntimeError("Missing source name")
            active = get_active_loopbacks()
            if args.source in active and active[args.source]:
                disable_loopback(args.source)
            else:
                enable_loopback(args.source, args.sink, args.latency, normalize_gain=args.normalize_gain)
        elif args.action == "disable-all":
            disable_all_loopbacks()
        elif args.action == "set-volume":
            if not args.source or args.volume < 0:
                raise RuntimeError("Missing source name or --volume")
            set_source_volume(args.source, args.volume)
    except Exception as exc:
        error = str(exc)

    try:
        payload = build_status(args.show_monitors, error=error)
    except Exception as exc:
        payload = {
            "ok": False,
            "error": error or str(exc),
            "sources": [],
            "sinks": [],
            "default_sink": "",
            "default_source": "",
            "active_count": 0,
            "total_loopback_modules": 0,
        }

    print(json.dumps(payload))
    return 0


if __name__ == "__main__":
    sys.exit(main())
