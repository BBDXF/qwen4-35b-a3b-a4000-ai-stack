#!/usr/bin/env python3
"""AI 网关系统信息服务：GET /sysinfo -> JSON（CPU/内存/GPU/磁盘/温度）。仅标准库。
由 nginx 网关反代并附带 X-Sysinfo-Key（本服务校验），不直接对外。"""
import json, os, platform, shutil, socket, subprocess, sys, time, glob
from datetime import datetime, timezone, timedelta
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

KEY = open(os.environ.get("SYSINFO_KEY_FILE", "/opt/ai-stack/sysinfo/key")).read().strip()
PORT = int(os.environ.get("SYSINFO_PORT", "9107"))


def read(path, default=""):
    try:
        with open(path) as f:
            return f.read()
    except Exception:
        return default


def cpu_times():
    out = []
    for line in read("/proc/stat").splitlines():
        if line.startswith("cpu"):
            p = line.split()
            v = list(map(int, p[1:9]))
            idle = v[3] + v[4]
            out.append((p[0], sum(v), idle))
    return out


def cpu_usage(interval=0.4):
    a = cpu_times(); time.sleep(interval); b = cpu_times()
    res = {}
    for (n, t1, i1), (_, t2, i2) in zip(a, b):
        dt = t2 - t1
        res[n] = round(100.0 * (dt - (i2 - i1)) / dt, 1) if dt > 0 else 0.0
    total = res.pop("cpu", None)
    cores = [res[k] for k in sorted(res, key=lambda s: int(s[3:]))]
    return total, cores


def cpu_temp():
    best, high = None, None
    for h in glob.glob("/sys/class/hwmon/hwmon*"):
        if read(h + "/name").strip() != "coretemp":
            continue
        for lab in glob.glob(h + "/temp*_label"):
            if read(lab).strip().startswith("Package"):
                base = lab[:-6]
                try:
                    best = int(read(base + "_input")) / 1000.0
                    high = int(read(base + "_max") or 0) / 1000.0 or None
                except Exception:
                    pass
        if best is None:
            vals = []
            for f in glob.glob(h + "/temp*_input"):
                try: vals.append(int(read(f)) / 1000.0)
                except Exception: pass
            if vals: best = max(vals)
    return best, high


def cpu_name():
    for line in read("/proc/cpuinfo").splitlines():
        if line.startswith("model name"):
            return line.split(":", 1)[1].strip()
    return platform.processor()


def meminfo():
    m = {}
    for line in read("/proc/meminfo").splitlines():
        k, v = line.split(":", 1)
        m[k] = int(v.split()[0]) * 1024
    total = m.get("MemTotal", 0); avail = m.get("MemAvailable", 0)
    used = total - avail
    return {"total": total, "used": used, "available": avail,
            "percent": round(100.0 * used / total, 1) if total else None,
            "swap_total": m.get("SwapTotal", 0), "swap_used": m.get("SwapTotal", 0) - m.get("SwapFree", 0)}


def num(x):
    try:
        return float(x)
    except Exception:
        return None


def gpus():
    q = "index,name,utilization.gpu,memory.used,memory.total,temperature.gpu,fan.speed,power.draw,power.limit,clocks.sm,clocks.max.sm,pstate"
    try:
        out = subprocess.run(["nvidia-smi", "--query-gpu=" + q, "--format=csv,noheader,nounits"],
                             capture_output=True, text=True, timeout=6).stdout
    except Exception:
        return []
    res = []
    for line in out.strip().splitlines():
        p = [s.strip() for s in line.split(",")]
        if len(p) < 12:
            continue
        i = lambda k: (int(num(p[k])) if num(p[k]) is not None else None)
        res.append({"index": i(0), "name": p[1], "util_pct": i(2), "mem_used_mib": i(3), "mem_total_mib": i(4),
                    "temp_c": i(5), "fan_pct": i(6), "power_w": num(p[7]), "power_limit_w": num(p[8]),
                    "clock_sm_mhz": i(9), "clock_max_sm_mhz": i(10), "pstate": p[11]})
    return res


def disks():
    res = []
    for mp in ("/",):
        try:
            u = shutil.disk_usage(mp)
            res.append({"mount": mp, "total": u.total, "used": u.used, "percent": round(100.0 * u.used / u.total, 1)})
        except Exception:
            pass
    return res


def os_name():
    for line in read("/etc/os-release").splitlines():
        if line.startswith("PRETTY_NAME="):
            return line.split("=", 1)[1].strip().strip('"')
    return platform.system()


def collect():
    total, cores = cpu_usage()
    t, hi = cpu_temp()
    up = float(read("/proc/uptime", "0 0").split()[0])
    la = os.getloadavg()
    tz = timezone(timedelta(seconds=-time.timezone if time.localtime().tm_isdst == 0 else -time.altzone))
    return {
        "time": datetime.now(tz).isoformat(timespec="seconds"),
        "hostname": socket.gethostname(), "os": os_name(), "kernel": platform.release(),
        "uptime_s": int(up), "load": [round(x, 2) for x in la],
        "cpu": {"name": cpu_name(), "cores": physical_cores(),
                "threads": os.cpu_count(), "usage_pct": total, "per_core": cores, "temp_c": t, "temp_high_c": hi},
        "memory": meminfo(), "gpus": gpus(), "disks": disks(),
    }


def physical_cores():
    s = set()
    for blk in read("/proc/cpuinfo").split("\n\n"):
        pid = cid = None
        for line in blk.splitlines():
            if line.startswith("physical id"): pid = line.split(":")[1].strip()
            elif line.startswith("core id"): cid = line.split(":")[1].strip()
        if cid is not None: s.add((pid, cid))
    return len(s) or None


class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def do_GET(self):
        if self.headers.get("X-Sysinfo-Key") != KEY:
            self.send_response(403); self.end_headers(); self.wfile.write(b"forbidden"); return
        if self.path.split("?")[0] not in ("/sysinfo", "/sysinfo/"):
            self.send_response(404); self.end_headers(); return
        d = collect()
        body = json.dumps(d, ensure_ascii=False).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers(); self.wfile.write(body)


if __name__ == "__main__":
    ThreadingHTTPServer(("0.0.0.0", PORT), H).serve_forever()
