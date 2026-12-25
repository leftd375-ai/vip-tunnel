#!/usr/bin/env bash
# ╭──────────────────────────────────────────────────────────────────────────╮
# │  VIP TUNNEL v3 — one file: Iran server + foreign server                   │
# │  Run it on the IRAN server as root:   bash vpn.sh                         │
# │  Afterwards just type:                vpn                                 │
# ╰──────────────────────────────────────────────────────────────────────────╯
#  3x-ui panel in Iran · Xray VLESS+REALITY chain to the foreign server (XHTTP + Vision, IPv6 + IPv4, best paths are measured) ·
#  automatic failover · Iranian sites direct · Google/YouTube through 2 WARP exits · watchdog · user ports found and opened by itself · hourly Telegram backup.
VERSION="3.1"
BRAND_ID=""                              # your Telegram ID, shown in the banner
PANEL_VER="v3.12.0"; IRAN_CORE="v26.3.27"; IRAN_CORE_MD5="6376f7da5befd0f8124214c3c69c3b92"; FOREIGN_CORE="v26.11.9"   # versions proven together
set -uo pipefail
export DEBIAN_FRONTEND=noninteractive LC_ALL=C.UTF-8 NEEDRESTART_SUSPEND=1
sqlite3() { command sqlite3 -cmd ".timeout 10000" "$@"; }
STATE=/etc/vpn-tunnel; LOG=/var/log/vpn-tunnel.log; KEY=$STATE/foreign_key; DB=/etc/x-ui/x-ui.db; AUTO=0
XRAY=/usr/local/x-ui/bin/xray-linux-amd64; APT="apt-get -qq -o DPkg::Lock::Timeout=180 -o Dpkg::Options::=--force-confold"
PORTS="443 9443 8443 2053 2083 2087 2096 10443"; SNIS="www.speedtest.net dl.google.com www.microsoft.com"

# ───────────────────────────── look & feel ─────────────────────────────
if [[ -t 1 ]]; then B=$'\e[1m'; D=$'\e[2m'; R=$'\e[31m'; G=$'\e[32m'; Y=$'\e[33m'; C=$'\e[36m'; M=$'\e[35m'; N=$'\e[0m'
else B=; D=; R=; G=; Y=; C=; M=; N=; fi
title() { echo; printf "  ${B}${C}%s${N}\n  ${D}──────────────────────────────────────────────${N}\n" "$*"; }
ok()    { printf "  ${G}✔${N} %s\n" "$*"; }
bad()   { printf "  ${R}✘${N} %s\n" "$*"; }
warn()  { printf "  ${Y}!${N} %s\n" "$*"; }
info()  { printf "  ${D}•${N} %s\n" "$*"; }
die()   { echo; bad "$*"; info "last lines of $LOG:"; tail -n 6 $LOG | cut -c1-160 | sed 's/^/      /'; exit 1; }
ask()   { local a; read -rp "  ${M}?${N} $1 " a </dev/tty; echo "$a"; }
yes_no(){ (( AUTO )) && return 0; local a; read -rp "  ${M}?${N} $1 ${D}[${2:-Y}/$([[ ${2:-Y} == Y ]] && echo n || echo y)]${N} " a </dev/tty; a=${a:-${2:-Y}}; [[ $a =~ ^[Yy] ]]; }
pause() { read -rp "  ${D}press Enter…${N}" _ </dev/tty; }
run() {   # run "label" command… → spinner, ✔/✘ and seconds; output goes to the log
  local label="$1" t=$SECONDS i=0 f='⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏'; shift; echo "### $(date '+%F %T') $label" >>"$LOG"
  ( "$@" ) >>"$LOG" 2>&1 </dev/null & local pid=$!
  if [[ -t 1 ]]; then while kill -0 $pid 2>/dev/null; do printf "\r  ${C}%s${N} %s " "${f:i++%10:1}" "$label"; sleep 0.1; done; printf "\r\e[K"; fi
  wait $pid; local rc=$?; if (( rc == 0 )); then ok "$label ($((SECONDS-t))s)"; else bad "$label"; fi; return $rc
}
banner() { clear 2>/dev/null || true
  printf "\n  ${C}╭──────────────────────────────────────────${N}\n  ${C}│${N}  ${B}${C}◆${N} ${B}VIP TUNNEL${N}  ${D}v%s${N}\n  ${C}│${N}  ${D}Iran ⇄ Foreign · REALITY · 3x-ui${N}\n" "$VERSION"
  [[ -n $BRAND_ID ]] && printf "  ${C}│${N}  ${D}by${N} ${Y}%s${N}\n" "$BRAND_ID"
  printf "  ${C}╰──────────────────────────────────────────${N}\n"; }

# ───────────────────────────── basics ─────────────────────────────
load_state() { IRAN=; FOREIGN=; FOREIGN6=; DOMAIN=; MODE=panel; TPORT=443; UPORTS=; P1=; P2=; SNI=; WARP=0; RESTORED=0; WEB=; HOSTS=; [[ -f $STATE/state ]] && . $STATE/state; true; }
save_state() { (umask 077; for v in IRAN FOREIGN FOREIGN6 DOMAIN MODE TPORT UPORTS P1 P2 SNI WARP RESTORED WEB HOSTS; do printf '%s=%q\n' $v "${!v}"; done > $STATE/state); }
my_ip()  { ip -4 route get 1.1.1.1 | awk '{for(i=1;i<=NF;i++)if($i=="src")print $(i+1)}'; }
my_ip6() { ip -6 route get 2606:4700:4700::1111 2>/dev/null | awk '{for(i=1;i<=NF;i++)if($i=="src")print $(i+1)}' | grep -v '^f[cde]'; true; }
valid_ip() { [[ $1 =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; }
ssh_port() { sshd -T 2>/dev/null | awk '/^port /{print $2}' | xargs; }
setting() { sqlite3 $DB "select value from settings where key='$1'"; }
need_tools() {
  local c miss=0; for c in curl sqlite3 python3 openssl sshpass ufw ssh-keygen; do command -v $c >/dev/null || miss=1; done
  (( miss == 0 )) || run "Installing required tools" bash -c "$APT update; $APT install -y curl wget sqlite3 python3 openssl socat ufw fail2ban cron sshpass ca-certificates" || die "Cannot install tools"; }
self_install() { mkdir -p $STATE; chmod 700 $STATE; touch $LOG; chmod 600 $LOG
  [[ -f "$0" && "$(readlink -f "$0")" != /usr/local/bin/vpn && "$0" != /dev/fd/* ]] && install -m755 "$0" /usr/local/bin/vpn; true; }
fetch() {   # GitHub is ~100 KB/s from Iran. With a tunnel up: through it. Before that: direct and through the foreign server race each other
  if [[ -n ${PROXY:-} ]]; then curl -fsSL --retry 3 --max-time 300 -x $PROXY "$1" -o "$2" && [[ -s $2 ]] && return 0; fi
  rm -f "$2.a" "$2.b"; local a b k
  ( curl -fsSL --retry 2 --max-time 400 "$1" -o "$2.a.t" && mv "$2.a.t" "$2.a" ) & a=$!
  ( fx "curl -fsSL --retry 2 --max-time 200 '$1'" > "$2.b.t" </dev/null && [[ -s $2.b.t ]] && mv "$2.b.t" "$2.b" ) & b=$!
  for k in $(seq 800); do [[ -s $2.a || -s $2.b ]] && break; kill -0 $a 2>/dev/null || kill -0 $b 2>/dev/null || break; sleep .5; done
  pkill -P $a; pkill -P $b; kill $a $b 2>/dev/null; wait $a $b 2>/dev/null
  if [[ -s $2.b ]]; then mv "$2.b" "$2"; elif [[ -s $2.a ]]; then mv "$2.a" "$2"; else rm -f "$2".[ab]*; return 1; fi; rm -f "$2".[ab]*; }

# tuning shared by both servers (also sent to the foreign server)
TUNING='
cat > /etc/sysctl.d/99-vpn-tuning.conf <<EOT
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
net.core.rmem_max = 33554432
net.core.wmem_max = 33554432
net.ipv4.tcp_rmem = 4096 87380 33554432
net.ipv4.tcp_wmem = 4096 65536 33554432
net.core.netdev_max_backlog = 16384
net.core.somaxconn = 8192
net.ipv4.tcp_max_syn_backlog = 8192
net.ipv4.tcp_fastopen = 3
net.ipv4.tcp_mtu_probing = 1
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.tcp_notsent_lowat = 16384
net.ipv4.tcp_fin_timeout = 15
net.ipv4.tcp_keepalive_time = 600
net.ipv4.tcp_tw_reuse = 1
net.ipv4.ip_local_port_range = 10240 65535
fs.file-max = 1048576
vm.swappiness = 10
EOT
sysctl --system >/dev/null 2>&1
swapon --show | grep -q . || { fallocate -l 1G /swapfile && chmod 600 /swapfile && mkswap /swapfile >/dev/null && swapon /swapfile && { grep -q "^/swapfile" /etc/fstab || echo "/swapfile none swap sw 0 0" >> /etc/fstab; }; }
printf "[sshd]\nenabled = true\nbackend = systemd\nmaxretry = 5\nfindtime = 10m\nbantime = 1h\n" > /etc/fail2ban/jail.local 2>/dev/null
systemctl enable --now fail2ban >/dev/null 2>&1; systemctl restart fail2ban >/dev/null 2>&1
timedatectl set-ntp true >/dev/null 2>&1 || true
'
write_parts() {   # helper programs carried inside this one file
  cat > $STATE/tunnel.py <<'PART'
"""measure: test every tunnel path like a phone would · apply: write the panel's Xray routing from the result (x-ui must be stopped)."""
import json, os, sqlite3, subprocess, sys, time
S = "/etc/vpn-tunnel/"; X = S + "xray"; G = "/usr/local/x-ui/bin/"
t = json.load(open(S + "tunnel.json"))
def ob(fam, net):
    u = {"id": t["uuid"], "encryption": "none"}
    s = {"network": net, "security": "reality",
         "realitySettings": {"serverName": t["sni"], "fingerprint": "chrome", "publicKey": t["pub"], "shortId": t["sid"], "spiderX": "/"},
         "sockopt": {"tcpFastOpen": True, "tcpKeepAliveIdle": 15, "tcpKeepAliveInterval": 5, "tcpUserTimeout": 10000}}
    if net == "tcp": u["flow"] = "xtls-rprx-vision"
    else: s["xhttpSettings"] = {"path": t["xpath"], "mode": "auto"}
    return {"tag": f"tunnel-{fam}-{net}", "protocol": "vless", "streamSettings": s, "settings": {"vnext": [
        {"address": t["ip6"] if fam == "v6" else t["ip"], "port": t["p1"] if net == "tcp" else t["p2"], "users": [u]}]}}
fams = (["v6"] if t.get("ip6") else []) + ["v4"]
outs = [ob(f, n) for f in fams for n in (("xhttp", "tcp") if t["p1"] != t["p2"] else ("xhttp",))]

def measure():
    c = {"log": {"loglevel": "none"}, "outbounds": outs,
         "inbounds": [{"tag": f"i{n}", "listen": "127.0.0.1", "port": 10970 + n, "protocol": "socks"} for n in range(len(outs))],
         "routing": {"rules": [{"type": "field", "inboundTag": [f"i{n}"], "outboundTag": o["tag"]} for n, o in enumerate(outs)]}}
    os.umask(0o077); f = S + "measure.json"; json.dump(c, open(f, "w"))
    p = subprocess.Popen([X, "run", "-c", f], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL); time.sleep(2)
    def curl(n, url, sec): return subprocess.run(["curl", "-s", "-o", "/dev/null", "--max-time", str(sec), "--socks5-hostname", f"127.0.0.1:{10970+n}",
                                                  "-w", "%{time_total} %{speed_download} %{http_code}", url], capture_output=True, text=True)
    res = {}
    for n, o in enumerate(outs):
        good, tm = 0, []
        for _ in range(8):
            r = curl(n, "https://www.instagram.com/static/", 6)
            if r.returncode == 0: good += 1; tm.append(float(r.stdout.split()[0]))
        # big downloads are what DPI kills: they must finish
        d = [curl(n, "https://speed.cloudflare.com/__down?bytes=10000000", 12) for _ in range(2)] if good >= 6 else []
        full = sum(r.returncode == 0 and r.stdout.endswith("200") for r in d)
        mb = max([float(r.stdout.split()[1]) * 8 / 1e6 for r in d] or [0])
        res[o["tag"]] = {"ok": good >= 7 and full == 2, "requests": good, "downloads": full, "ms": round(sorted(tm)[len(tm)//2]*1000) if tm else 0, "mbit": round(mb)}
        print(o["tag"], res[o["tag"]], flush=True)
    p.terminate(); p.wait(); os.unlink(f)
    json.dump(res, open(S + "paths.json", "w"))
    sys.exit(0 if any(r["ok"] for r in res.values()) else 1)

def proxy():
    try: r = json.load(open(S + "paths.json"))
    except Exception: r = {}
    best = max(outs, key=lambda o: (r.get(o["tag"], {}).get("ok", False), r.get(o["tag"], {}).get("mbit", 0)))
    os.umask(0o077); json.dump({"log": {"loglevel": "none"}, "inbounds": [{"listen": "127.0.0.1", "port": 10809, "protocol": "socks"}], "outbounds": [best]}, open(S + "proxy.json", "w"))

def apply():
    try: res = json.load(open(S + "paths.json"))
    except Exception: res = {}
    good = [o["tag"] for o in outs if res.get(o["tag"], {}).get("ok")] or [o["tag"] for o in outs]
    fam = max(fams, key=lambda f: (sum(f in g for g in good), f == "v6"))     # family with more healthy paths; IPv6 on a tie
    main = [g for g in good if f"-{fam}-" in g]
    other = [g for g in good if g not in main] or [o["tag"] for o in outs if o["tag"] not in main] or main
    json.dump({"main": main, "backup": other[0]}, open(S + "choice.json", "w"))
    dom = ["ext:geosite_IR.dat:ir", "domain:ir"] if os.path.exists(G + "geosite_IR.dat") else ["domain:ir"]
    ip = ["ext:geoip_IR.dat:ir"] if os.path.exists(G + "geoip_IR.dat") else ["geoip:ir"]
    F = lambda **k: {"type": "field", **k}
    tpl = {"log": {"access": "none", "dnsLog": False, "error": "", "loglevel": "warning", "maskAddress": ""},
      "api": {"services": ["HandlerService", "LoggerService", "StatsService", "RoutingService"], "tag": "api"},
      "inbounds": [{"listen": "127.0.0.1", "port": 62789, "protocol": "tunnel", "settings": {"rewriteAddress": "127.0.0.1"}, "tag": "api"},
                   {"listen": "127.0.0.1", "port": 10808, "protocol": "socks", "settings": {"udp": False}, "tag": "local-socks"}],
      "outbounds": outs + [{"tag": "direct", "protocol": "freedom", "settings": {"finalRules": [{"action": "block", "ip": ["geoip:private"]}, {"action": "allow"}]}},
                           {"tag": "blocked", "protocol": "blackhole", "settings": {}}],
      # health check must NOT be a Google site: Google leaves through WARP, and a WARP hiccup would look like a dead tunnel
      "observatory": {"subjectSelector": ["tunnel-"], "probeURL": "https://cp.cloudflare.com/generate_204", "probeInterval": "10s", "enableConcurrency": True},
      "routing": {"domainStrategy": "AsIs", "balancers": [{"tag": "tunnel", "selector": main, "strategy": {"type": "leastPing"}, "fallbackTag": other[0]}],
        "rules": [F(inboundTag=["api"], outboundTag="api"), F(inboundTag=["local-socks"], balancerTag="tunnel"),
                  F(network="udp", port="443", outboundTag="blocked"), F(ip=["geoip:private"], outboundTag="blocked"),
                  F(protocol=["bittorrent"], outboundTag="blocked"), F(domain=dom, outboundTag="direct"), F(ip=ip, outboundTag="direct"),
                  F(network="tcp,udp", balancerTag="tunnel")]},
      "policy": {"levels": {"0": {"statsUserDownlink": True, "statsUserOnline": True, "statsUserUplink": True, "handshake": 8, "connIdle": 300, "bufferSize": 512}},
                 "system": {"statsInboundDownlink": True, "statsInboundUplink": True, "statsOutboundDownlink": True, "statsOutboundUplink": True}},
      "stats": {}, "metrics": {"listen": "127.0.0.1:11111", "tag": "metrics_out"}}
    d = sqlite3.connect("/etc/x-ui/x-ui.db", timeout=20); v = json.dumps(tpl, indent=2)
    if not d.execute("update settings set value=? where key='xrayTemplateConfig'", (v,)).rowcount:
        d.execute("insert into settings(key,value) values('xrayTemplateConfig',?)", (v,))
    for i, s in d.execute("select id, stream_settings from inbounds").fetchall():      # keeps phones connected while idle
        s = json.loads(s or "{}"); o = s.get("sockopt") or {}; o.update(tcpKeepAliveIdle=45, tcpKeepAliveInterval=15); s["sockopt"] = o
        d.execute("update inbounds set stream_settings=? where id=?", (json.dumps(s, indent=2), i))
    d.commit(); print("main", main, "backup", other[0])
def forward():
    try: res = json.load(open(S + "paths.json"))
    except Exception: res = {}
    good = [o["tag"] for o in outs if res.get(o["tag"], {}).get("ok")] or [o["tag"] for o in outs]
    rest = [o["tag"] for o in outs if o["tag"] not in good] or good
    ports = [int(p) for p in sys.argv[2:]]; F = lambda **k: {"type": "field", **k}
    c = {"log": {"loglevel": "warning"}, "outbounds": outs,
         "inbounds": [{"tag": "local-socks", "listen": "127.0.0.1", "port": 10808, "protocol": "socks"}] +
                     [{"tag": f"port-{p}", "port": p, "protocol": "dokodemo-door", "settings": {"address": "127.0.0.1", "port": p, "network": "tcp,udp"},
                       "streamSettings": {"sockopt": {"tcpKeepAliveIdle": 45, "tcpKeepAliveInterval": 15}}} for p in ports],
         "observatory": {"subjectSelector": ["tunnel-"], "probeURL": "https://cp.cloudflare.com/generate_204", "probeInterval": "10s", "enableConcurrency": True},
         "routing": {"balancers": [{"tag": "tunnel", "selector": good, "strategy": {"type": "leastPing"}, "fallbackTag": rest[0]}], "rules": [F(network="tcp,udp", balancerTag="tunnel")]},
         "policy": {"levels": {"0": {"handshake": 8, "connIdle": 300, "bufferSize": 512}}}}
    os.umask(0o077); json.dump(c, open(S + "forward.json", "w"), indent=1); print("ports", ports, "paths", good)
{"measure": measure, "proxy": proxy, "apply": apply, "forward": forward}[sys.argv[1]]()
PART
  cat > $STATE/panel.py <<'PART'
"""setup: panel https + (only when the panel has no inbound) one inbound per user port, with a test user; x-ui must be stopped.
cert NAME IP: gives a new certificate to the running panel."""
import json, os, re, secrets, sqlite3, subprocess, sys, time, uuid
d = sqlite3.connect("/etc/x-ui/x-ui.db", timeout=20); CMD = sys.argv[1]
if CMD == "cert": DOM, IP, CERT = sys.argv[2], sys.argv[3], "/root/cert/" + sys.argv[2]
else: DOM, IP, CERT = os.environ["DOMAIN"], os.environ["IP"], os.environ["CERT"]
X = "/usr/local/x-ui/bin/xray-linux-amd64"; HOST = DOM or IP
def put(k, v):
    if not d.execute("update settings set value=? where key=?", (v, k)).rowcount: d.execute("insert into settings(key,value) values(?,?)", (k, v))
put("webCertFile", CERT + "/fullchain.pem"); put("webKeyFile", CERT + "/privkey.pem")
put("subCertFile", CERT + "/fullchain.pem"); put("subKeyFile", CERT + "/privkey.pem")
for k in ("webDomain", "subDomain", "webListen", "subListen"): d.execute("update settings set value='' where key=?", (k,))
if CMD == "cert":
    if DOM != IP:      # links made with the IP now show the domain
        for i, s in d.execute("select id, stream_settings from inbounds").fetchall():
            s = json.loads(s or "{}"); hit = [e for e in s.get("externalProxy") or [] if e.get("dest") == IP]
            for e in hit: e["dest"] = DOM
            if hit: d.execute("update inbounds set stream_settings=? where id=?", (json.dumps(s), i))
    rc = 0
    for i, s in d.execute("select id, stream_settings from inbounds").fetchall():      # TLS user ports that only had the temporary certificate
        s = json.loads(s or "{}"); hit = [c for c in (s.get("tlsSettings") or {}).get("certificates", []) if "/cert/self/" in (c.get("certificateFile") or "")] if s.get("security") == "tls" else []
        for c in hit: c["certificateFile"], c["keyFile"] = CERT + "/fullchain.pem", CERT + "/privkey.pem"
        if hit and DOM != IP: rc = 3; d.execute("update inbounds set stream_settings=? where id=?", (json.dumps(s), i))
    d.commit(); sys.exit(rc)
PORTS = [int(x) for x in os.environ.get("UPORTS", "").split()] or [443, 8080]
used = set() if os.environ.get("KEEPWEB") else set(PORTS)       # the panel's own ports must not collide with user ports
for k, dflt in (("webPort", 2053), ("subPort", 2096)):
    v = (d.execute("select value from settings where key=?", (k,)).fetchone() or [dflt])[0]; v = int(v)
    while v in used: v = 20000 + secrets.randbelow(30000)
    put(k, str(v)); used.add(v)
if os.environ.get("RESTORED") == "1":      # leftovers of the old server: its own IP as listen address, and its IP in the links
    for i, l, s in d.execute("select id, listen, stream_settings from inbounds").fetchall():
        s = json.loads(s or "{}")
        if re.fullmatch(r"[0-9.]+", l or "") and not l.startswith("127."): l = ""
        for e in s.get("externalProxy") or []:
            if re.fullmatch(r"[0-9.]+", e.get("dest") or ""): e["dest"] = IP
        d.execute("update inbounds set listen=?, stream_settings=? where id=?", (l, json.dumps(s), i))
cols = [r[1] for r in d.execute("pragma table_info(inbounds)")]
for i, s in d.execute("select id, stream_settings from inbounds").fetchall():       # restored TLS inbounds: certificate files of THIS server
    s = json.loads(s or "{}")
    if s.get("security") == "tls":
        for c in s["tlsSettings"].get("certificates", []):
            if c.get("certificateFile") and not os.path.exists(c["certificateFile"]):
                c["certificateFile"], c["keyFile"] = CERT + "/fullchain.pem", CERT + "/privkey.pem"
                d.execute("update inbounds set stream_settings=? where id=?", (json.dumps(s), i))
if not d.execute("select count(*) from inbounds").fetchone()[0]:
    k = [l.split(":", 1)[1].strip() for l in subprocess.run([X, "x25519"], capture_output=True, text=True).stdout.splitlines() if ":" in l]
    proxy = lambda p: [{"forceTls": "same", "dest": HOST, "port": p, "remark": ""}]
    real = {"network": "tcp", "security": "reality", "tcpSettings": {"acceptProxyProtocol": False, "header": {"type": "none"}},
            "realitySettings": {"show": False, "xver": 0, "target": "www.aparat.com:443", "serverNames": ["www.aparat.com", "aparat.com"], "privateKey": k[0],
                "minClientVer": "", "maxClientVer": "", "maxTimediff": 0, "shortIds": [secrets.token_hex(n) for n in (8, 6, 4)], "mldsa65Seed": "",
                "settings": {"publicKey": k[1], "fingerprint": "chrome", "serverName": "", "spiderX": "/", "mldsa65Verify": ""}}}
    http = {"network": "tcp", "security": "none", "tcpSettings": {"acceptProxyProtocol": False, "header": {"type": "http",
            "request": {"version": "1.1", "method": "GET", "path": ["/"], "headers": {"Host": ["www.digikala.com"], "User-Agent": ["Mozilla/5.0"],
                        "Accept-Encoding": ["gzip, deflate"], "Connection": ["keep-alive"]}},
            "response": {"version": "1.1", "status": "200", "reason": "OK", "headers": {"Content-Type": ["text/html"], "Connection": ["keep-alive"]}}}}}
    sniff = json.dumps({"enabled": True, "destOverride": ["http", "tls", "quic"], "metadataOnly": False, "routeOnly": True}); ids = {}
    for n, port in enumerate(PORTS):        # 1st, 3rd, … REALITY (best) · 2nd, 4th, … VMess that looks like plain http (works on other networks)
        remark = ("VIP", "Backup")[n % 2] + (f"-{port}" if n > 1 else "")
        proto, st, base = (("vless", real, {"clients": [], "decryption": "none", "encryption": "none", "fallbacks": []}), ("vmess", http, {"clients": []}))[n % 2]
        st = {**st, "externalProxy": proxy(port)}
        v = {"user_id": 1, "up": 0, "down": 0, "total": 0, "remark": remark, "enable": 1, "expiry_time": 0, "listen": "", "port": port, "protocol": proto,
             "settings": json.dumps(base), "stream_settings": json.dumps(st), "tag": f"inbound-{port}", "sniffing": sniff}
        if "share_addr_strategy" in cols: v["share_addr_strategy"] = "node"
        v = {a: b for a, b in v.items() if a in cols}
        ids[port] = d.execute(f"insert into inbounds({','.join(v)}) values({','.join('?'*len(v))})", list(v.values())).lastrowid
    now = int(time.time() * 1000); FL = "xtls-rprx-vision"
    cid = d.execute("insert into clients(email,sub_id,uuid,flow,security,limit_ip,total_gb,expiry_time,enable,comment,created_at,updated_at)"
                    " values('test',?,?,?,'auto',0,0,0,1,'test user',?,?)", (secrets.token_hex(8), str(uuid.uuid4()), FL, now, now)).lastrowid
    for n, (p, i) in enumerate(ids.items()): d.execute("insert into client_inbounds(client_id,inbound_id,flow_override,created_at) values(?,?,?,?)", (cid, i, "" if n % 2 else FL, now))
    d.execute("insert or ignore into client_traffics(inbound_id,enable,email,up,down,expiry_time,total) values(?,1,'test',0,0,0,0)", (ids[PORTS[0]],))
d.commit()
PART
  cat > $STATE/backup.py <<'PART'
#!/usr/bin/env python3
"""Reads a 3x-ui backup and prints shell variables: where the panel was, its ports, users and domains."""
import json, os, re, shlex, sqlite3, subprocess, sys
f = sys.argv[1]; d = sqlite3.connect(f"file:{f}?mode=ro", uri=True); q = lambda s, *a: d.execute(s, a).fetchall()
S = dict(q("select key,value from settings")); num = lambda k, v: int(S.get(k) or v)
try: T = json.loads(S.get("xrayTemplateConfig") or "{}")
except ValueError: T = {}
# an Iran panel sends users on to another server; a foreign panel lets them out directly (WARP or a local proxy does not count)
def away(o):
    if o.get("protocol") not in ("vless", "vmess", "trojan", "shadowsocks", "socks", "http", "hysteria", "hysteria2"): return False
    return not re.search(r'"(address)": *"(127\.|localhost|::1)', json.dumps(o))
prox = [o.get("tag", "") for o in T.get("outbounds") or [] if away(o)]
R = T.get("routing") or {}; used = {r.get("outboundTag") for r in R.get("rules") or []}
sel = [x for b in R.get("balancers") or [] for x in b.get("selector") or []]
iran = any(t in used or any(t.startswith(x) for x in sel) for t in prox) or bool(prox and away(T["outbounds"][0]))
try: users, active = q("select count(*), coalesce(sum(enable=1),0) from clients")[0]
except sqlite3.Error:                                   # older panel version: users are inside the inbounds
    c = [x for (s,) in q("select settings from inbounds") for x in json.loads(s or "{}").get("clients") or []]; users, active = len(c), sum(x.get("enable", True) for x in c)
hosts = set()
for (s,) in q("select stream_settings from inbounds where enable=1"):
    hosts |= {e.get("dest", "") for e in json.loads(s or "{}").get("externalProxy") or []}
try: hosts |= {r[0] or "" for r in q("select share_addr from inbounds where enable=1")}
except sqlite3.Error: pass
try: hosts |= {r[0] or "" for r in q("select address from hosts")}
except sqlite3.Error: pass
hosts |= {S.get("webDomain") or "", S.get("subDomain") or ""}
hosts = sorted(h for h in hosts if re.fullmatch(r"[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}", h))
path = S.get("webBasePath") or "/"
out = {"SIDE": "Iran" if iran else "foreign", "BWEB": num("webPort", 2053), "BPATH": path if re.fullmatch(r"[\w/.-]+", path) else "/", "BSUB": num("subPort", 2096),
       "BUSERS": users, "BACTIVE": active, "BHOSTS": " ".join(hosts)}
for k, v in out.items(): print(f"{k}={shlex.quote(str(v))}")
PART
  cat > $STATE/e2e.py <<'PART'
#!/usr/bin/env python3
"""Build a local Xray test client for EVERY user inbound of the 3x-ui panel (vless/vmess/trojan/shadowsocks,
tcp/xhttp/ws/grpc, tls/reality/none). Writes /etc/vpn-tunnel/test.json and prints "tag socksport name" lines."""
import base64, json, subprocess, sys

XRAY = "/usr/local/x-ui/bin/xray-linux-amd64"
cfg = json.load(open("/usr/local/x-ui/bin/config.json"))
ins, outs, rules, lines = [], [], [], []
n = 0
for i in cfg["inbounds"]:
    proto, port = i.get("protocol"), i.get("port")
    clients = (i.get("settings") or {}).get("clients") or []
    if proto not in ("vless", "vmess", "trojan", "shadowsocks") or not clients:
        continue
    s, cl = i.get("streamSettings") or {}, clients[0]
    net, sec = s.get("network", "tcp"), s.get("security", "none")
    st = {"network": net, "security": sec}
    k = net + "Settings"
    if k in s:
        st[k] = {x: s[k][x] for x in ("path", "host", "mode", "serviceName", "header", "headers") if x in s[k]}
    addr = "127.0.0.1"
    if sec == "tls":
        sn = s["tlsSettings"].get("serverName") or ""
        st["tlsSettings"] = {"serverName": sn, "fingerprint": "chrome", "alpn": s["tlsSettings"].get("alpn") or ["h2", "http/1.1"]}
        addr = sn or addr
    elif sec == "reality":
        r = s["realitySettings"]
        pub = subprocess.run([XRAY, "x25519", "-i", r["privateKey"]], capture_output=True, text=True).stdout
        pub = next((l.split(":", 1)[1].strip() for l in pub.splitlines() if l.lower().startswith(("public", "password"))), "")
        st["realitySettings"] = {"serverName": r["serverNames"][0], "publicKey": pub, "shortId": (r.get("shortIds") or [""])[0],
                                 "fingerprint": "chrome", "spiderX": "/"}
    if proto == "vless":
        o = {"protocol": "vless", "settings": {"vnext": [{"address": addr, "port": port,
             "users": [{"id": cl["id"], "encryption": "none", "flow": cl.get("flow", "")}]}]}}
    elif proto == "vmess":
        o = {"protocol": "vmess", "settings": {"vnext": [{"address": addr, "port": port, "users": [{"id": cl["id"], "security": "auto"}]}]}}
    elif proto == "trojan":
        o = {"protocol": "trojan", "settings": {"servers": [{"address": addr, "port": port, "password": cl["password"]}]}}
    else:  # shadowsocks (2022 multi-user: password = server key + ":" + user key)
        se = i["settings"]; method = cl.get("method") or se.get("method")
        pw = cl["password"]
        if method.startswith("2022") and se.get("password"):
            pw = se["password"] + ":" + pw
        o = {"protocol": "shadowsocks", "settings": {"servers": [{"address": addr, "port": port, "method": method, "password": pw}]}}
    n += 1
    tag = f"t{n}"
    o.update({"tag": "o" + tag, "streamSettings": st})
    outs.append(o)
    ins.append({"tag": "i" + tag, "listen": "127.0.0.1", "port": 10950 + n, "protocol": "socks"})
    rules.append({"type": "field", "inboundTag": ["i" + tag], "outboundTag": "o" + tag})
    lines.append(f"{10950 + n} {proto}/{net}/{sec}:{port}")
json.dump({"log": {"loglevel": "error"}, "inbounds": ins, "outbounds": outs, "routing": {"rules": rules}},
          open(sys.argv[1] if len(sys.argv) > 1 else "/etc/vpn-tunnel/test.json", "w"))
print("\n".join(lines))
PART
  cat > $STATE/foreign.py <<'PART'
"""Foreign server: writes the REALITY tunnel config. args: SNI P1 P2 IP IP6 [user ports that a panel on THIS server listens on]"""
import json, os, secrets, shutil, subprocess, sys, time
SNI, P1, P2, IP, IP6 = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4], sys.argv[5].strip("-")
PORTS = sys.argv[6:]          # forward mode
C = "/usr/local/etc/xray/config.json"; os.umask(0o077); X = "/usr/local/bin/xray"
def out(*a): return subprocess.run([X, *a], capture_output=True, text=True).stdout.strip()
k = {l.split(":")[0].lower(): l.split(":", 1)[1].strip() for l in out("x25519").splitlines() if ":" in l}
priv = next(v for a, v in k.items() if "private" in a); pub = next(v for a, v in k.items() if "public" in a or "password" in a)
u, sid, xp = out("uuid"), secrets.token_hex(8), "/" + secrets.token_hex(6)
def inb(tag, port, net, extra, client):
    return {"tag": tag, "port": port, "protocol": "vless", "settings": {"clients": [client], "decryption": "none"},
      "streamSettings": {"network": net, "security": "reality", "realitySettings": {"dest": SNI + ":443", "serverNames": [SNI], "privateKey": priv, "shortIds": [sid]},
                         "sockopt": {"tcpKeepAliveIdle": 15, "tcpKeepAliveInterval": 5, "tcpUserTimeout": 15000}, **extra},
      "sniffing": {"enabled": not PORTS, "destOverride": ["http", "tls", "quic"], "routeOnly": False, "domainsExcluded": ["courier.push.apple.com"]}}
ins = [inb("tunnel-xhttp", P2, "xhttp", {"xhttpSettings": {"path": xp, "mode": "auto"}}, {"id": u})]
if P1 != P2: ins.append(inb("tunnel-tcp", P1, "tcp", {}, {"id": u, "flow": "xtls-rprx-vision"}))
F = lambda **a: {"type": "field", **a}
c = {"log": {"loglevel": "warning"}, "inbounds": ins,
     "outbounds": [{"tag": "direct", "protocol": "freedom", "settings": {"domainStrategy": "UseIPv6v4" if IP6 else "UseIPv4"}}, {"tag": "blocked", "protocol": "blackhole"}] +
                  ([{"tag": "local", "protocol": "freedom", "settings": {"finalRules": [{"action": "allow"}]}}] if PORTS else []),
     "routing": {"domainStrategy": "AsIs", "rules": ([F(ip=["127.0.0.1"], port=",".join(PORTS), outboundTag="local")] if PORTS else []) + [F(ip=["geoip:private"], outboundTag="blocked"), F(protocol=["bittorrent"], outboundTag="blocked"),
        F(port="25,465,587,2525,23,135-139,445,3389,1900", outboundTag="blocked")]},
     "policy": {"levels": {"0": {"handshake": 8, "connIdle": 300, "bufferSize": 512}}}}
if os.path.exists(C) and os.path.getsize(C) > 5: shutil.copy2(C, f"/root/xray-config-old-{int(time.time())}.json")
with open(C, "w") as f: json.dump(c, f, indent=1)
json.dump({"ip": IP, "ip6": IP6, "uuid": u, "pub": pub, "sid": sid, "xpath": xp, "sni": SNI, "p1": P1, "p2": P2}, open("/root/tunnel.json", "w"))
sys.exit(subprocess.run([X, "run", "-test", "-c", C], stdout=subprocess.DEVNULL).returncode)
PART
  cat > $STATE/warp.py <<'PART'
"""Foreign server: Google/YouTube/Gemini leave through two free Cloudflare WARP identities (main + standby). Rolls back if it does not help."""
import base64, datetime, json, os, re, shutil, subprocess, sys, time, urllib.request
C = "/usr/local/etc/xray/config.json"; X = "/usr/local/bin/xray"; A = "/root/warp-accounts.json"; os.umask(0o077)
V6 = bool(subprocess.run(["ip", "-6", "route", "show", "default"], capture_output=True, text=True).stdout.strip())
EPS = [e for e in ("[2606:4700:d0::a29f:c005]:2408", "188.114.97.6:2408", "[2606:4700:d0::a29f:c001]:500", "[2606:4700:d0::a29f:c002]:2408", "162.159.192.5:2408", "188.114.97.3:2408")
       if V6 or e[0] != "["]
std = lambda s: base64.b64encode(base64.urlsafe_b64decode(s + "=" * (-len(s) % 4))).decode()
def account():
    k = {l.split(":")[0].lower(): l.split(":", 1)[1].strip() for l in subprocess.run([X, "x25519"], capture_output=True, text=True).stdout.splitlines() if ":" in l}
    priv = std(next(v for a, v in k.items() if "private" in a)); pub = std(next(v for a, v in k.items() if "public" in a or "password" in a))
    now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.000Z")
    r = urllib.request.Request("https://api.cloudflareclient.com/v0a2158/reg", json.dumps({"key": pub, "install_id": "", "fcm_token": "", "tos": now, "type": "Android", "model": "PC", "locale": "en_US"}).encode(),
        {"Content-Type": "application/json", "User-Agent": "okhttp/3.12.1", "CF-Client-Version": "a-6.10-2158"})
    c = json.load(urllib.request.urlopen(r, timeout=20))["config"]; a = c["interface"]["addresses"]
    return {"secretKey": priv, "address": [a["v4"] + "/32", a["v6"] + "/128"], "peer": c["peers"][0]["public_key"]}
def outb(tag, a, ep):   # noKernelTun: two kernel interfaces with the same WARP address would break each other
    return {"tag": tag, "protocol": "wireguard", "settings": {"secretKey": a["secretKey"], "address": a["address"], "mtu": 1280, "domainStrategy": "ForceIPv6v4" if V6 else "ForceIPv4v6",
            "noKernelTun": True, "peers": [{"publicKey": a["peer"], "endpoint": ep, "allowedIPs": ["0.0.0.0/0", "::/0"], "keepAlive": 25}]}}
def get(port, url, *x): return subprocess.run(["curl", "-s", "-L", "--max-time", "8", "--socks5-hostname", f"127.0.0.1:{port}", *x, url], capture_output=True, text=True).stdout
def country(port):
    h = get(port, "https://policies.google.com/terms", "-A", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) Chrome/143.0", "-H", "Accept-Language: en-US")
    m = re.search(r"Country version:?\s*([A-Z][a-z]+)", re.sub(r"<[^>]*>", " ", h)); return m.group(1) if m else ""
def usable(a):
    for ep in EPS:
        json.dump({"log": {"loglevel": "none"}, "inbounds": [{"listen": "127.0.0.1", "port": 18777, "protocol": "socks"}], "outbounds": [outb("w", a, ep)]}, open("/run/w.json", "w"))
        p = subprocess.Popen([X, "run", "-c", "/run/w.json"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL); time.sleep(1.2)
        c = country(18777); p.terminate(); p.wait(); os.unlink("/run/w.json"); print(ep, c or "no answer", flush=True)
        if c and c not in ("Iran", "Russia", "China", "Syria", "Cuba"): return ep
try: acc = json.load(open(A))
except Exception: acc = [account(), account()]; json.dump(acc, open(A, "w"))
eps = [usable(a) for a in acc]
if not all(eps): print("no suitable Google exit found; nothing changed"); sys.exit(3)
c = json.load(open(C)); shutil.copy2(C, "/root/xray-config-before-warp.json"); F = lambda **a: {"type": "field", **a}
c["inbounds"] = [i for i in c["inbounds"] if not i["tag"].startswith("probe-")] + [{"tag": f"probe-{t}", "listen": "127.0.0.1", "port": p, "protocol": "socks"} for t, p in (("a", 10811), ("b", 10812), ("all", 10813))]
c["outbounds"] = [o for o in c["outbounds"] if o["tag"] not in ("warp", "wexit2")] + [outb("warp", acc[0], eps[0]), outb("wexit2", acc[1], eps[1])]
c["api"] = {"tag": "api", "listen": "127.0.0.1:10815", "services": ["HandlerService"]}
c["observatory"] = {"subjectSelector": ["warp", "wexit2"], "probeURL": "https://www.gstatic.com/generate_204", "probeInterval": "10s", "enableConcurrency": True}
R = c["routing"]; R["balancers"] = [{"tag": "google", "selector": ["warp"], "strategy": {"type": "leastPing"}, "fallbackTag": "wexit2"}]
R["rules"] = [F(inboundTag=["probe-a"], outboundTag="warp"), F(inboundTag=["probe-b"], outboundTag="wexit2")] + [r for r in R["rules"] if r.get("balancerTag") != "google" and not (r.get("inboundTag") or [""])[0].startswith("probe-")] \
    + [F(domain=["geosite:youtube", "geosite:google", "domain:ipinfo.io", "domain:ipdata.co", "domain:whatismyip.com", "domain:whatismyipaddress.com"], balancerTag="google")]
json.dump(c, open("/run/new.json", "w"), indent=1)
def load(src): open(C, "w").write(open(src).read()); subprocess.run(["systemctl", "restart", "xray"]); time.sleep(2)
if subprocess.run([X, "run", "-test", "-c", "/run/new.json"], stdout=subprocess.DEVNULL).returncode: sys.exit("bad config; nothing changed")
load("/run/new.json"); os.unlink("/run/new.json"); subprocess.run(["/usr/local/bin/warp-heal"]); time.sleep(2)
cc = country(10813) or country(10813); print("Google sees:", cc)
if not cc or cc in ("Iran", "Russia"): load("/root/xray-config-before-warp.json"); print("rolled back"); sys.exit(3)
subprocess.run(["systemctl", "enable", "-q", "--now", "warp-heal.timer"])
PART
  cat > $STATE/warp-heal <<'PART'
#!/usr/bin/env python3
"""Every minute: if a WARP exit is stuck, replace only that exit inside the running Xray (no restart, customers stay connected)."""
import json, os, subprocess, sys, syslog, threading, time
CFG = sys.argv[1] if len(sys.argv) > 1 else "/usr/local/etc/xray/config.json"
OFF = int(sys.argv[2]) if len(sys.argv) > 2 else 0          # port offset, for isolated tests
X = "/usr/local/bin/xray"; API = f"--server=127.0.0.1:{10815 + OFF}"
EPS = ["[2606:4700:d0::a29f:c005]:2408", "188.114.97.6:2408", "[2606:4700:d0::a29f:c001]:500", "[2606:4700:d0::a29f:c002]:2408", "162.159.192.5:2408"] * 2
os.umask(0o077)
if not subprocess.run(["ip", "-6", "route", "show", "default"], capture_output=True, text=True).stdout.strip(): EPS = [e for e in EPS if e[0] != "["]   # V6 = no
def ok(port):
    return subprocess.run(["curl", "-s", "-o", "/dev/null", "--max-time", "3", "--socks5-hostname", f"127.0.0.1:{port + OFF}",
                           "https://www.gstatic.com/generate_204"]).returncode == 0
def api(*a): return subprocess.run([X, "api", a[0], API, *a[1:]], capture_output=True, text=True, timeout=15)
def log(m): syslog.openlog("warp-heal"); syslog.syslog(m); print(m)
def heal(tag, port):
    if ok(port) or ok(port): return
    o = [x for x in json.load(open(CFG))["outbounds"] if x["tag"] == tag][0]; t0 = time.time()
    for ep in EPS:
        o["settings"]["peers"][0]["endpoint"] = ep; f = f"/run/warp-heal-{tag}-{OFF}.json"
        with open(f, "w") as h: json.dump({"outbounds": [o]}, h)
        api("rmo", tag); r = api("ado", f); os.unlink(f); time.sleep(1)
        if ok(port): log(f"{tag} was stuck -> renewed via {ep} in {time.time() - t0:.0f}s"); return
        if r.returncode: log(f"{tag} api error: {(r.stderr or r.stdout)[-160:]}")
    log(f"{tag} still down after {len(EPS)} tries")
T = [threading.Thread(target=heal, args=a) for a in (("warp", 10811), ("wexit2", 10812))]
for t in T: t.start()
for t in T: t.join()
PART
  cat > $STATE/ports.py <<'PART'
#!/usr/bin/env python3
"""Finds every port that users connect to (from the panel) and opens it in the firewall.  list | open"""
import json, os, sqlite3, subprocess, sys
DB = os.environ.get("XUI_DB", "/etc/x-ui/x-ui.db"); SEEN = "/etc/vpn-tunnel/open-ports"
d = sqlite3.connect(f"file:{DB}?mode=ro", uri=True, timeout=20); rows = []
for i, port, proto, st, se, listen in d.execute("select id,port,protocol,stream_settings,settings,listen from inbounds where enable=1 order by port"):
    if (listen or "").startswith(("127.", "@", "/")) or not port: continue                      # not reachable from outside
    try: n = d.execute("select count(*) from client_inbounds ci join clients c on c.id=ci.client_id where ci.inbound_id=? and c.enable=1", (i,)).fetchone()[0]
    except sqlite3.Error: n = len(json.loads(se or "{}").get("clients") or [])
    if not n: continue                                      # no active user: stays closed (an open proxy port would be abused)
    net = json.loads(st or "{}").get("network", "tcp")
    if proto.startswith(("hysteria", "wireguard", "tuic")) or net in ("kcp", "mkcp", "quic", "hysteria"): kinds = ["udp"]
    elif proto in ("shadowsocks", "mixed", "socks", "tunnel", "dokodemo-door"): kinds = ["tcp", "udp"]
    else: kinds = ["tcp"]
    rows.append((port, proto, n, kinds))
if sys.argv[1:] == ["list"]:
    for port, proto, n, kinds in rows: print(f"{port} {proto} {n} {'+'.join(kinds)}")
else:
    want = sorted({f"{p}/{k}" for p, _, _, ks in rows for k in ks}); old = open(SEEN).read().split() if os.path.exists(SEEN) else []
    if want != old or sys.argv[1:] == ["open"]:
        bad = [w for w in want if subprocess.run(["ufw", "allow", w, "comment", "vpn-users"], stdout=subprocess.DEVNULL).returncode]
        for w in set(old) - set(want): subprocess.run(["ufw", "delete", "allow", w], stdout=subprocess.DEVNULL, stdin=subprocess.DEVNULL)   # inbound was removed
        if bad: sys.exit("could not open " + " ".join(bad))
        with open(SEEN, "w") as f: f.write(" ".join(want))
        print("open:", " ".join(want))
PART
  cat > $STATE/tunnel-watchdog <<'PART'
#!/usr/bin/env bash
# Tunnel watchdog (every minute) — finds WHY the tunnel is down and reports it to Telegram.
# Repairs what it can; writes to the journal only.
S=/var/lib/tunnel-watchdog; Q=$S/queue; mkdir -p $S; export TZ=Asia/Tehran
now() { date '+%H:%M'; }
queue() { logger -t tunnel-watchdog "$*"; }      # journal only: Telegram is used for backups, nothing else
via() { curl -s -o /dev/null --max-time 8 --socks5-hostname 127.0.0.1:10808 "$1"; }
# Two independent NON-Google sites: Google uses the separate German exit (WARP), whose trouble must never look like a dead tunnel.
tunnel_ok() { via https://cp.cloudflare.com/generate_204 || via https://www.instagram.com/static/ || { sleep 3; via https://cp.cloudflare.com/generate_204; }; }
google_check() {   # the German exit alone: report it, never restart anything for it
  if via https://www.gstatic.com/generate_204 || via https://www.gstatic.com/generate_204; then
    if [[ -f $S/google_since ]]; then
      (( $(cat $S/google_n) >= 3 )) && queue "✅ یوتیوب و گوگل دوباره وصل شدن (از $(cat $S/google_since) تا $(now) مشکل داشتن؛ اینستاگرام و بقیه وصل بودن)"
      logger -t tunnel-watchdog "google exit back after $(cat $S/google_n) min"; rm -f $S/google_since $S/google_n
    fi
  else
    [[ -f $S/google_since ]] || now > $S/google_since; echo $(( $(cat $S/google_n 2>/dev/null || echo 0) + 1 )) > $S/google_n
    logger -t tunnel-watchdog "google exit failed ($(cat $S/google_n)), tunnel OK"
  fi
}

diagnose() {   # prints one Persian line: the most likely cause
  python3 - <<'PY'
import json, os, socket, subprocess, time
def run(c): return subprocess.run(c, shell=True, capture_output=True, text=True).returncode == 0
# 1) Iran server resources
la = os.getloadavg()[0]; cpus = os.cpu_count() or 1
mem = {l.split(":")[0]: int(l.split()[1]) for l in open("/proc/meminfo")}
mem_free = mem["MemAvailable"] * 100 // mem["MemTotal"]
st = os.statvfs("/"); disk_used = 100 - st.f_bavail * 100 // st.f_blocks
if mem_free < 5 or la > cpus * 3 or disk_used > 95:
    print(f"منابع سرور ایران تموم شده بود (رم آزاد {mem_free}٪، بار CPU {la:.1f}، دیسک {disk_used}٪ پر)"); raise SystemExit
# 2) Iran panel
if not run("systemctl is-active --quiet x-ui || systemctl is-active --quiet vpn-forward"):
    print("پنل سرور ایران (x-ui) از کار افتاده بود"); raise SystemExit
# 3) Iran internet
dom = run("curl -s -o /dev/null --max-time 8 https://www.digikala.com")
intl = run("curl -s -o /dev/null --max-time 8 https://github.com") or run("curl -s -o /dev/null --max-time 8 https://www.speedtest.net")
if not dom: print("اینترنت سرور ایران کامل قطع بود (مشکل دیتاسنتر ایران)"); raise SystemExit
if not intl: print("اینترنت بین‌الملل سرور ایران قطع بود (قطعی/اختلال اینترنت ایران، نه مشکل سرورها)"); raise SystemExit
# 4) foreign endpoints: refused = server on but Xray off · timeout = IP blocked or server off
c = json.load(open("/etc/vpn-tunnel/forward.json" if os.path.exists("/etc/systemd/system/vpn-forward.service") else "/usr/local/x-ui/bin/config.json"))
eps = sorted({(o["settings"]["vnext"][0]["address"], o["settings"]["vnext"][0]["port"]) for o in c["outbounds"] if o["tag"].startswith("tunnel-")})
res = {}
for a, p in eps:
    fam = socket.AF_INET6 if ":" in a else socket.AF_INET
    s = socket.socket(fam); s.settimeout(5)
    try: s.connect((a, p)); res[(a, p)] = "open"
    except ConnectionRefusedError: res[(a, p)] = "refused"
    except OSError: res[(a, p)] = "timeout"
    finally: s.close()
v4 = [v for (a, p), v in res.items() if ":" not in a]; v6 = [v for (a, p), v in res.items() if ":" in a]
ping4 = any(run(f"ping -c 2 -W 2 -q {a}") for a, p in eps if ":" not in a)
if res and all(v == "refused" for v in res.values()):
    print("سرور خارج روشن بود ولی Xray روش کار نمی‌کرد (سرویس تانل خارج خاموش)")
elif res and all(v == "timeout" for v in res.values()):
    print("سرور خارج کامل در دسترس نبود: یا خاموش/ری‌استارت بود یا IPش فیلتر شده" + (" — پینگ جواب می‌داد، پس احتمالاً پورت‌ها/IP فیلتر شده" if ping4 else ""))
elif v4 and all(v == "timeout" for v in v4) and "open" in v6:
    print("IPv4 سرور خارج فیلتر شده بود (IPv6 سالم بود)")
elif v6 and all(v == "timeout" for v in v6) and "open" in v4:
    print("IPv6 سرور خارج قطع بود (IPv4 سالم بود)")
elif all(v == "open" for v in res.values()):
    print("سرور خارج در دسترس بود ولی اتصال تانل قطع می‌شد: فیلترینگ (DPI) یا گیر کردن تانل")
else:
    print("اختلال در بخشی از مسیرها: " + ", ".join(f"{a}:{p}={v}" for (a, p), v in res.items()))
PY
}

SVC=x-ui; [[ -f /etc/systemd/system/vpn-forward.service ]] && SVC=vpn-forward
[[ $SVC == vpn-forward ]] || /usr/local/bin/vpn-ports sync 2>&1 | logger -t vpn-ports     # an inbound added in the panel gets its port opened within a minute
if [[ ! -f /run/tunnel-watchdog.boot ]]; then touch /run/tunnel-watchdog.boot; queue "🔄 سرور ایران روشن شد / ری‌استارت شد — ساعت $(now)"; fi
if ! systemctl is-active --quiet $SVC; then
  systemctl restart $SVC; sleep 5; echo "پنل ایران خاموش بود → دوباره روشن شد ($(now))" >> $S/actions
fi
if tunnel_ok; then
  if [[ -f $S/down_since ]]; then
    mins=$(( ( $(date +%s) - $(cat $S/down_epoch) ) / 60 ))
    queue "✅ تانل دوباره وصل شد
⏱ قطعی: از $(cat $S/down_since) تا $(now) (حدود $mins دقیقه)
🔎 علت: $(cat $S/cause 2>/dev/null || echo 'اختلال کوتاه شبکه (کمتر از ۳ دقیقه)')
🛠 $( [[ -s $S/actions ]] && tr '\n' ' ' < $S/actions || echo 'خودش وصل شد، کاری لازم نبود')"
    rm -f $S/down_since $S/down_epoch $S/cause $S/actions
  fi
  rm -f $S/fails; google_check; exit 0
fi
n=$(( $(cat $S/fails 2>/dev/null || echo 0) + 1 )); echo $n > $S/fails
[[ -f $S/down_since ]] || { now > $S/down_since; date +%s > $S/down_epoch; }
logger -t tunnel-watchdog "tunnel check failed ($n)"
(( n >= 3 )) || exit 0
cause=$(diagnose); [[ -f $S/cause ]] || echo "$cause" > $S/cause
case "$cause" in
  *"DPI"*|*"گیر کردن"*|*"پنل سرور ایران"*)
    if (( n == 5 || n % 15 == 0 )); then systemctl restart $SVC; echo "تانل/پنل ری‌استارت شد ($(now))" >> $S/actions; fi ;;
esac
PART
}

# ───────────────────────────── foreign server (driven over SSH) ─────────────────────────────
SSHO="-o UserKnownHostsFile=$STATE/known_hosts -o StrictHostKeyChecking=accept-new -o ConnectTimeout=12 -o ServerAliveInterval=15"
fx()  { ssh -i $KEY $SSHO -o IdentitiesOnly=yes -o BatchMode=yes root@"$FOREIGN" "$@"; }
fcp() { scp -q -i $KEY $SSHO -o IdentitiesOnly=yes -o BatchMode=yes "${@:1:$#-1}" root@"$FOREIGN":"${!#}"; }
foreign_login() {
  [[ -f $KEY ]] || ssh-keygen -q -t ed25519 -N "" -C vpn-tunnel -f $KEY
  local e pw i; e=$(fx true 2>&1) && { ok "Connected to foreign server $FOREIGN"; return 0; }
  if [[ $e == *"IDENTIFICATION HAS CHANGED"* ]]; then
    warn "The identity of $FOREIGN changed. That is normal ONLY if you reinstalled its system."
    (( AUTO )) && die "Identity of $FOREIGN changed"; yes_no "Did you reinstall it?" n || die "Stopped for safety"
    ssh-keygen -q -R "$FOREIGN" -f $STATE/known_hosts >/dev/null 2>&1; fx true 2>/dev/null && { ok "Connected"; return 0; }
  fi
  (( AUTO )) && die "No SSH key access to $FOREIGN"
  for i in 1 2 3; do
    read -rsp "  ${M}?${N} Root password of ${B}$FOREIGN${N} (hidden, never stored): " pw </dev/tty; echo
    if SSHPASS="$pw" sshpass -e ssh-copy-id -i $KEY.pub $SSHO root@"$FOREIGN" >>"$LOG" 2>&1 && fx true 2>/dev/null; then unset pw; ok "Connected to foreign server"; return 0; fi
    bad "Login failed"
  done; die "Cannot log in to $FOREIGN"; }

check_servers() {
  title "Checking servers"; local q='echo "$(nproc) CPU · $(free -m | awk "/Mem/{print \$2}") MB RAM · $(. /etc/os-release; echo $PRETTY_NAME) · $(uname -m)"' x p
  info "Iran     $(my_ip) · $(bash -c "$q")"; info "Foreign  $FOREIGN · $(fx "$q" 2>/dev/null)"
  [[ $(uname -m) == x86_64 && $(fx uname -m) == x86_64 ]] || die "Only normal x86_64 servers are supported"
  p=$(ping -c 20 -i 0.2 -q "$FOREIGN" | awk -F'[/, ]+' '/loss/{for(i=1;i<=NF;i++)if($i~/%/)l=$i} /rtt/{printf "%.0f ms · jitter %.0f · loss %s",$8,$10,l}'); [[ -n $p ]] && ok "Ping Iran → foreign: $p" || warn "Ping is blocked (fine, the real test comes later)"
  FOREIGN6=$(fx "ip -6 route get 2606:4700:4700::1111 2>/dev/null" | awk '{for(i=1;i<=NF;i++)if($i=="src")print $(i+1)}' | grep -v '^f[cde]')
  if [[ -n $FOREIGN6 && -n $(my_ip6) ]] && timeout 6 bash -c "</dev/tcp/$FOREIGN6/22" 2>/dev/null; then ok "IPv6 works between the servers (harder to filter)"; else FOREIGN6=; info "No IPv6 between the servers: IPv4 is used"; fi
  fx 'curl -s -o /dev/null --max-time 8 https://www.instagram.com' && ok "Foreign server has free internet" || die "Foreign server has no internet"
  if fx "ss -tlnpH | grep -vE 'sshd|systemd|xray|127\.|\[::1\]' | grep -q ." 2>/dev/null; then warn "The foreign server already runs other services. They stay, but a clean server is better."; fi
  save_state; }

foreign_prepare() {   # only what the tunnel needs; the long system update comes last
  { cat $STATE/tuning.sh; } | fx "cat > /root/vpn-tuning.sh"
  fx "export DEBIAN_FRONTEND=noninteractive NEEDRESTART_SUSPEND=1; $APT update; $APT install -y curl unzip python3 openssl ufw fail2ban iproute2 || exit 1
    /usr/local/bin/xray version 2>/dev/null | grep -q '${FOREIGN_CORE#v}' || { curl -fsSL --retry 3 https://github.com/XTLS/Xray-install/raw/main/install-release.sh -o /root/xi.sh && bash /root/xi.sh install --version $FOREIGN_CORE; }
    bash /root/vpn-tuning.sh; /usr/local/bin/xray version | head -1"; }

pick_ports() {   # $TPORT first
  local PORTS="$TPORT $PORTS" q; [[ $MODE == forward ]] && { q=""; for p in $PORTS; do [[ " $UPORTS " == *" $p "* ]] || q+=" $p"; done; PORTS=$q; }; PORTS=$(xargs -n1 <<<"$PORTS" | awk '!s[$0]++' | xargs)
 #   # which ports REALLY reach the foreign server? (datacenters intercept some) — a secret token proves it
  local a4 a6 tok free p s4="" s6="" best; a4=$(my_ip); a6=$(my_ip6); tok=$(openssl rand -hex 12)
  free=$(fx "for p in $PORTS; do o=\$(ss -tlnpH \"sport = :\$p\"); [ -z \"\$o\" ] || echo \"\$o\" | grep -q '\"xray\"' && echo \$p; done" | xargs); echo "free: $free"
  fx "systemctl stop xray 2>/dev/null; ufw status | grep -q 'Status: active' && for p in $free; do for a in $a4 $a6; do ufw allow from \$a to any port \$p proto tcp comment vpn-probe; done; done
      mkdir -p /root/vpnprobe; cat > /root/vpnprobe/srv.py; (nohup python3 /root/vpnprobe/srv.py $tok $free >/dev/null 2>&1 &); sleep 1.5" <<'PY'
import socket, sys, threading, time
tok = (sys.argv[1] + "\n").encode()
def serve(p):
    try: s = socket.create_server(("::", p), family=socket.AF_INET6, dualstack_ipv6=True, backlog=64)
    except OSError: s = socket.create_server(("0.0.0.0", p), backlog=64)
    while True: c, _ = s.accept(); c.sendall(tok); c.close()
for p in sys.argv[2:]: threading.Thread(target=serve, args=(int(p),), daemon=True).start()
time.sleep(60)
PY
  hit() { local n=0 i; for i in 1 2 3; do [[ "$(timeout 5 bash -c "exec 3<>/dev/tcp/$1/$2 && head -c 24 <&3" 2>/dev/null)" == "$tok" ]] && ((n++)); done; (( n >= 2 )); }
  for p in $free; do hit "$FOREIGN" $p && s4+=" $p"; [[ -n $FOREIGN6 ]] && hit "$FOREIGN6" $p && s6+=" $p"; done
  fx "pkill -f vpnprobe/srv.py; rm -r /root/vpnprobe; for n in \$(ufw status numbered | grep vpn-probe | grep -oE '^\[ *[0-9]+' | tr -d '[ ' | sort -rn); do ufw --force delete \$n; done >/dev/null; true"
  echo "reach v4:$s4 | v6:$s6"
  best=$([[ "$s4 $s6 " == *" $TPORT "* ]] && echo $TPORT; for p in $PORTS; do [[ "$s4 " == *" $p "* && "$s6 " == *" $p "* ]] && echo $p; done; for p in $s6 $s4; do echo $p; done)
  read -r P2 P1 _ < <(awk '!s[$0]++' <<<"$best" | xargs); [[ -n $P2 ]] || return 1; P1=${P1:-$P2}
  [[ -z $s6 ]] && FOREIGN6=""
  SNI=""; for p in $SNIS; do curl -s -o /dev/null --max-time 6 --tlsv1.3 https://$p && fx "curl -s -o /dev/null --max-time 6 --tlsv1.3 --http2 https://$p" && { SNI=$p; break; }; done; SNI=${SNI:-www.speedtest.net}
  echo "ports $P1 $P2 sni $SNI"; save_state; }

foreign_setup() {
  fcp $STATE/foreign.py $STATE/warp.py $STATE/warp-heal /root/ || return 1
  fx "set -e; python3 /root/foreign.py $SNI $P1 $P2 $FOREIGN ${FOREIGN6:--} $([[ $MODE == forward ]] && echo $UPORTS); chown nobody /usr/local/etc/xray/config.json; install -m755 /root/warp-heal /usr/local/bin/warp-heal
    mkdir -p /etc/systemd/system/xray.service.d
    printf '[Unit]\nAfter=network-online.target\nWants=network-online.target\nStartLimitIntervalSec=0\n[Service]\nLimitNOFILE=1048576\nRestart=always\nRestartSec=3\n' > /etc/systemd/system/xray.service.d/override.conf
    printf '[Unit]\nDescription=Renew a stuck WARP exit without restarting Xray\n[Service]\nType=oneshot\nExecStart=/usr/local/bin/warp-heal\nTimeoutStartSec=120\n' > /etc/systemd/system/warp-heal.service
    printf '[Unit]\nDescription=WARP exit check\n[Timer]\nOnBootSec=30\nOnUnitActiveSec=45\nAccuracySec=5\n[Install]\nWantedBy=timers.target\n' > /etc/systemd/system/warp-heal.timer
    systemctl disable -q --now warp-heal.timer 2>/dev/null || true
    systemctl daemon-reload; systemctl enable -q xray; systemctl restart xray; sleep 1.5; systemctl is-active -q xray
    for n in \$(ufw status numbered | grep vpn-tunnel | grep -oE '^\[ *[0-9]+' | tr -d '[ ' | sort -rn); do ufw --force delete \$n; done >/dev/null
    for q in \$(sshd -T | awk '/^port /{print \$2}'); do ufw allow \$q/tcp; done >/dev/null
    for a in $(my_ip) $(my_ip6); do for p in $P1 $P2; do ufw allow from \$a to any port \$p proto tcp comment vpn-tunnel; done; done >/dev/null
    if [ $MODE = panel ] && ufw status | grep -q inactive && ! ss -tlnpH | grep -vE 'sshd|systemd|xray|127\.|\[::1\]' | grep -q .; then ufw default deny incoming; ufw --force enable; fi >/dev/null; cat /root/tunnel.json" > $STATE/tunnel.new || return 1
  python3 -c "import json;d=json.load(open('$STATE/tunnel.new'));assert d['uuid'] and d['pub']" && install -m600 $STATE/tunnel.new $STATE/tunnel.json; rm -f $STATE/tunnel.new; }
google_exit() { fx "python3 /root/warp.py"; }

# ───────────────────────────── Iran: panel ─────────────────────────────
core_install() {   # the exact Xray core for Iran (newer ones refuse old phone apps); also carries the first tunnel
  echo "$IRAN_CORE_MD5  $STATE/xray" | md5sum -c 2>/dev/null && return 0
  fetch https://github.com/XTLS/Xray-core/releases/download/$IRAN_CORE/Xray-linux-64.zip $STATE/core.zip || return 1
  python3 -c "import zipfile;open('$STATE/xray.new','wb').write(zipfile.ZipFile('$STATE/core.zip').read('xray'))"; rm -f $STATE/core.zip
  echo "$IRAN_CORE_MD5  $STATE/xray.new" | md5sum -c && install -m755 $STATE/xray.new $STATE/xray; local rc=$?; rm -f $STATE/xray.new; return $rc; }
proxy_on() {   # temporary tunnel for fast downloads while the panel does not exist yet
  proxy_off; python3 $STATE/tunnel.py proxy && { $STATE/xray run -c $STATE/proxy.json >/dev/null 2>&1 & PROXY_PID=$!; }; sleep 1.5
  curl -s -o /dev/null --max-time 10 -x socks5h://127.0.0.1:10809 https://github.com && export PROXY=socks5h://127.0.0.1:10809; true; }
proxy_off() { [[ -n ${PROXY_PID:-} ]] && kill $PROXY_PID 2>/dev/null; unset PROXY PROXY_PID; rm -f $STATE/proxy.json; true; }
panel_install() {
  if [[ ! -x /usr/local/x-ui/x-ui ]]; then
    fetch https://raw.githubusercontent.com/MHSanaei/3x-ui/$PANEL_VER/install.sh $STATE/xui-install.sh || return 1
    ( [[ -n ${PROXY:-} ]] && export https_proxy=$PROXY HTTPS_PROXY=$PROXY; XUI_NONINTERACTIVE=1 bash $STATE/xui-install.sh $PANEL_VER </dev/null )
    [[ -x /usr/local/x-ui/x-ui ]] || return 1
  fi
  if ! cmp -s $STATE/xray $XRAY; then systemctl stop x-ui; cp -n $XRAY $STATE/xray-original; install -m755 $STATE/xray $XRAY; fi
  mkdir -p /etc/systemd/system/x-ui.service.d
  printf "[Unit]\nAfter=network-online.target\nWants=network-online.target\nStartLimitIntervalSec=0\n[Service]\nRestart=always\nRestartSec=5\nLimitNOFILE=1048576\n" > /etc/systemd/system/x-ui.service.d/vpn-tunnel.conf
  systemctl daemon-reload; systemctl enable -q x-ui; }
cert_dir() { local d; for d in "$DOMAIN" "${IRAN:-$(my_ip)}"; do [[ -n $d && -s /root/cert/$d/fullchain.pem ]] && openssl x509 -in /root/cert/$d/fullchain.pem -noout -checkend 3600 >/dev/null && { echo /root/cert/$d; return; }; done; echo /root/cert/self; }
get_cert() {   # self-signed, until a real one exists (menu 4)
  [[ $(cert_dir) == */self ]] || return 0; mkdir -p /root/cert/self; [[ -s /root/cert/self/fullchain.pem ]] || openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 3650 -subj "/CN=$(my_ip)" -keyout /root/cert/self/privkey.pem -out /root/cert/self/fullchain.pem; }
cert_issue() {   # domain or IP, from Let's Encrypt
  local n=$1 a=/root/.acme.sh/acme.sh opt="" rc; valid_ip "$n" && opt="--certificate-profile shortlived --days 3"
  curl -s -o /dev/null --max-time 8 --socks5-hostname 127.0.0.1:10808 https://github.com && export PROXY=socks5h://127.0.0.1:10808
  if [[ ! -x $a ]]; then fetch https://raw.githubusercontent.com/acmesh-official/acme.sh/master/acme.sh $STATE/acme.sh && ( cd $STATE && sh ./acme.sh --install --home /root/.acme.sh ) || return 1; fi
  ufw status | grep -q inactive || ufw allow 80/tcp
  ss -tlnH "sport = :80" | grep -q . && { echo "port 80 is busy"; return 1; }
  $a --issue -d "$n" --standalone --server letsencrypt --keylength ec-256 $opt; rc=$?
  if (( rc != 0 && rc != 2 )) && [[ -n ${PROXY:-} ]]; then https_proxy=$PROXY $a --issue -d "$n" --standalone --server letsencrypt --keylength ec-256 $opt; rc=$?; fi     # Let's Encrypt itself through the tunnel
  (( rc == 0 || rc == 2 )) || return 1; mkdir -p /root/cert/$n; chmod 700 /root/cert/$n
  $a --install-cert -d "$n" --ecc --fullchain-file /root/cert/$n/fullchain.pem --key-file /root/cert/$n/privkey.pem --reloadcmd "pkill -HUP -x x-ui || true"      # HUP reloads the panel page only, users stay connected
  [[ -s /root/cert/$n/fullchain.pem ]]; }
cert_use() { local rc; save_db cert; python3 $STATE/panel.py cert "$1" "${IRAN:-$(my_ip)}"; rc=$?; case $rc in 0) pkill -HUP -x x-ui ;; 3) systemctl restart x-ui ;; *) return 1 ;; esac; sleep 3; curl -s -o /dev/null --max-time 8 --resolve "$1:$(setting webPort):127.0.0.1" "https://$1:$(setting webPort)$(setting webBasePath)"; }
save_db() { sqlite3 $DB ".backup $STATE/x-ui-before-$1-$(date +%m%d-%H%M%S).db"; ls -t $STATE/x-ui-before-*.db | tail -n +11 | xargs -r rm -f; }
panel_configure() { local rc; save_db panel; systemctl stop x-ui; DOMAIN="$DOMAIN" IP="${IRAN:-$(my_ip)}" CERT=$(cert_dir) UPORTS="$UPORTS" RESTORED=$RESTORED python3 $STATE/panel.py setup; rc=$?; systemctl start x-ui; return $rc; }
tunnel_apply() { save_db tunnel; systemctl stop x-ui; python3 $STATE/tunnel.py apply; local rc=$? i; systemctl start x-ui
  for i in $(seq 40); do ss -tlnH "sport = :10808" | grep -q . && break; sleep .25; done; (( rc == 0 )) && systemctl is-active -q x-ui; }
user_ports() {   # shows the ports users are on
  local l; l=$(python3 $STATE/ports.py list) || return 1; [[ -n $l ]] || { info "No user port in the panel yet"; return 0; }
  while read -r p proto n k; do ok "User port $p · $proto · $n users · $k"; done <<<"$l"; }
iran_firewall() { local p; for p in $(ssh_port) 80 $UPORTS; do ufw allow $p; done
  if [[ $MODE == panel && -f $DB ]]; then for p in $(setting webPort) $(setting subPort); do ufw allow $p/tcp; done; python3 $STATE/ports.py open || return 1; fi
  ufw default deny incoming; ufw default allow outgoing; ufw --force enable; }
forward_apply() {   # no panel here: user ports → tunnel → the same ports on the foreign server
  python3 $STATE/tunnel.py forward $UPORTS && $STATE/xray run -test -c $STATE/forward.json || return 1
  printf "[Unit]\nDescription=VPN port tunnel\nAfter=network-online.target\nWants=network-online.target\nStartLimitIntervalSec=0\n[Service]\nExecStart=$STATE/xray run -c $STATE/forward.json\nRestart=always\nRestartSec=3\nLimitNOFILE=1048576\n[Install]\nWantedBy=multi-user.target\n" > /etc/systemd/system/vpn-forward.service
  systemctl daemon-reload; systemctl enable -q vpn-forward; systemctl restart vpn-forward; sleep 2; systemctl is-active -q vpn-forward; }
foreign_panel() {   # the backup's panel goes to the foreign server
  fcp $STATE/restore.db $STATE/panel.py /root/ || return 1
  fx "set -e; umask 077; X=/usr/local/x-ui
    if [ ! -x \$X/x-ui ]; then curl -fsSL --retry 3 https://raw.githubusercontent.com/MHSanaei/3x-ui/$PANEL_VER/install.sh -o /root/xui-install.sh; XUI_NONINTERACTIVE=1 bash /root/xui-install.sh $PANEL_VER </dev/null || true; [ -x \$X/x-ui ]; fi
    systemctl stop x-ui
    if ! echo '$IRAN_CORE_MD5  '\$X/bin/xray-linux-amd64 | md5sum -c >/dev/null 2>&1; then curl -fsSL --retry 3 https://github.com/XTLS/Xray-core/releases/download/$IRAN_CORE/Xray-linux-64.zip -o /root/core.zip
      python3 -c \"import zipfile;open('/root/core','wb').write(zipfile.ZipFile('/root/core.zip').read('xray'))\"; echo '$IRAN_CORE_MD5  /root/core' | md5sum -c; install -m755 /root/core \$X/bin/xray-linux-amd64; rm -f /root/core /root/core.zip; fi
    if [ -f $DB ]; then cp -p $DB /root/x-ui-before-\$(date +%m%d-%H%M%S).db; fi; rm -f $DB-wal $DB-shm; mkdir -p /etc/x-ui; install -m600 /root/restore.db $DB; rm -f /root/restore.db
    mkdir -p /root/cert/self; [ -s /root/cert/self/fullchain.pem ] || openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 3650 -subj /CN=$IRAN -keyout /root/cert/self/privkey.pem -out /root/cert/self/fullchain.pem
    DOMAIN= IP=$IRAN CERT=/root/cert/self UPORTS='$UPORTS' RESTORED=1 KEEPWEB=1 python3 /root/panel.py setup; systemctl enable -q x-ui; systemctl start x-ui; sleep 4; systemctl is-active -q x-ui"; }
forward_off() { [[ ! -f /etc/systemd/system/vpn-forward.service ]] || { systemctl disable -q --now vpn-forward; rm -f /etc/systemd/system/vpn-forward.service; systemctl daemon-reload; }; }
forward_test() { local p n=0 k l; for k in 1 2 3 4 5; do curl -s -o /dev/null --max-time 8 --socks5-hostname 127.0.0.1:10808 https://www.instagram.com/static/ && ((n++)); done
  (( n >= 4 )) && ok "Tunnel $n/5" || bad "Tunnel $n/5"; l=" $(fx "ss -tlnH" | awk '{sub(/.*:/,"",$4);print $4}' | xargs) "
  for p in $UPORTS; do [[ $l == *" $p "* ]] && ok "Port $p → foreign port $p" || warn "Port $p is tunneled, but nothing listens on port $p of the foreign server yet"; done; (( n >= 4 )); }
guards() {
  install -m755 $STATE/tunnel-watchdog /usr/local/bin/tunnel-watchdog; install -m755 $STATE/ports.py /usr/local/bin/vpn-ports
  printf "[Unit]\nDescription=Tunnel watchdog\n[Service]\nType=oneshot\nExecStart=/usr/local/bin/tunnel-watchdog\n" > /etc/systemd/system/tunnel-watchdog.service
  printf "[Unit]\nDescription=Tunnel watchdog\n[Timer]\nOnBootSec=2min\nOnUnitActiveSec=1min\nAccuracySec=10s\n[Install]\nWantedBy=timers.target\n" > /etc/systemd/system/tunnel-watchdog.timer
  cat > /usr/local/bin/xui-tg-backup <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ -f /etc/xui-tg-backup.conf ]] || exit 0; . /etc/xui-tg-backup.conf
T=$(mktemp -d); trap 'rm -r "$T"' EXIT
F="$T/xui-$(TZ=Asia/Tehran date +%Y%m%d-%H%M).db"; sqlite3 /etc/x-ui/x-ui.db ".backup $F"; U=$(sqlite3 "$F" "select count(*) from clients"); gzip -9 "$F"
curl -s --max-time 60 --socks5-hostname 127.0.0.1:10808 -F chat_id="$CHAT_ID" -F disable_notification=true \
  -F caption="🗄 بکاپ پنل · 👥 $U کاربر · 🕒 $(TZ=Asia/Tehran date '+%H:%M')" -F document=@"$F.gz" "https://api.telegram.org/bot$TOKEN/sendDocument" | grep -q '"ok":true'
EOF
  chmod 700 /usr/local/bin/xui-tg-backup
  printf "[Unit]\nDescription=3x-ui Telegram backup\n[Service]\nType=oneshot\nExecStart=/usr/local/bin/xui-tg-backup\n" > /etc/systemd/system/xui-tg-backup.service
  printf "[Unit]\nDescription=3x-ui Telegram backup every hour\n[Timer]\nOnBootSec=3min\nOnUnitActiveSec=1h\n[Install]\nWantedBy=timers.target\n" > /etc/systemd/system/xui-tg-backup.timer
  systemctl daemon-reload; systemctl enable -q --now tunnel-watchdog.timer; [[ ! -f /etc/xui-tg-backup.conf ]] || systemctl enable -q --now xui-tg-backup.timer; }

# ───────────────────────────── test like a customer ─────────────────────────────
e2e_test() {
  local all=0 port name ip n k g xp map; map=$(python3 $STATE/e2e.py $STATE/test.json) || return 1; [[ -n $map ]] || warn "No user in the panel yet"
  chmod 600 $STATE/test.json; $XRAY run -c $STATE/test.json >/dev/null 2>&1 & xp=$!; sleep 2
  while read -r port name; do
    [[ -n $port ]] || continue; n=0; for k in 1 2 3 4 5; do curl -s -o /dev/null --max-time 7 --socks5-hostname 127.0.0.1:$port https://www.instagram.com/static/ && ((n++)); done
    ip=$(curl -s --max-time 10 --socks5-hostname 127.0.0.1:$port https://api64.ipify.org)
    if (( n >= 4 )) && [[ $ip == "$FOREIGN" || ( -n $FOREIGN6 && $ip == "$FOREIGN6" ) || $ip == *:* && -n $FOREIGN6 ]]; then ok "Inbound ${name##*:} · Instagram $n/5 · exit IP $ip"; else bad "Inbound ${name##*:} · Instagram $n/5 · exit IP ${ip:-none}"; all=1; fi
  done <<<"$map"
  kill $xp 2>/dev/null; wait $xp 2>/dev/null; rm -f $STATE/test.json
  local P="--socks5-hostname 127.0.0.1:10808"
  n=0; for k in 1 2 3; do curl -s -o /dev/null --max-time 8 $P https://cp.cloudflare.com/generate_204 && ((n++)); done; (( n >= 2 )) && ok "Tunnel $n/3" || { bad "Tunnel $n/3"; all=1; }
  g=$(curl -s -o /dev/null --max-time 9 $P -w '%{http_code}' https://www.youtube.com/); [[ $g == 200 ]] && ok "YouTube opens" || warn "YouTube answered $g"
  info "Speed $(curl -s -o /dev/null --max-time 10 $P -w '%{speed_download}' 'https://speed.cloudflare.com/__down?bytes=30000000' | awk '{print int($1*8/1e6)}') Mbit/s"; return $all; }
show_paths() { python3 - <<'PY'
import json
r = json.load(open("/etc/vpn-tunnel/paths.json"))
for t, v in r.items(): print(f"  {'✔' if v['ok'] else '✘'} {t[7:]:9} {v['requests']}/8 requests · {v['downloads']}/2 big downloads · {v['ms']} ms · {v['mbit']} Mbit/s")
PY
}

# ───────────────────────────── questions ─────────────────────────────
ask_iran() { local v me; me=$(my_ip); while :; do v=$(ask "1) Iran server IP ${D}[$me]${N}:"); v=${v:-$me}
    valid_ip "$v" || { bad "Not an IPv4 address"; continue; }
    if [[ $v == "$me" || $me =~ ^(10|192\.168|172\.(1[6-9]|2[0-9]|3[01])|100)\. ]]; then IRAN=$v; return; fi
    bad "You are on $me now. Run this script on the Iran server $v itself."; done; }
ask_foreign() { local v; while :; do v=$(ask "${1:-}Foreign server IP:"); valid_ip "$v" && [[ $v != "${IRAN:-}" ]] && { FOREIGN=$v; return; }; bad "Enter the IPv4 address of the foreign server"; done; }
valid_port() { [[ $1 =~ ^[0-9]{1,5}$ ]] && (( 10#$1 >= 1 && 10#$1 <= 65535 )); }
ask_tport() { local v; while :; do v=$(ask "3) Tunnel port ${D}[443]${N}:"); v=${v:-443}; valid_port "$v" && [[ " $(ssh_port) " != *" $v "* ]] && { TPORT=$((10#$v)); return; }; bad "Enter one free port (1-65535)"; done; }
ports_ok() {   # "443, 8080" → UPORTS="443 8080"
  local p o out=""; for p in ${1//[,،]/ }; do valid_port "$p" || { bad "'$p' is not a port"; return 1; }; p=$((10#$p))
    [[ " $(ssh_port) 62789 10808 10809 11111 " != *" $p "* ]] || { bad "Port $p is needed by the server itself"; return 1; }
    o=$(ss -tlnpH "sport = :$p"); [[ -z $o || $o == *'"xray'* || $o == *'"x-ui"'* ]] || { bad "Port $p is already used here by $(grep -oE '\(\("[^"]+' <<<"$o" | head -1 | cut -c4-)"; return 1; }
    [[ " $out " == *" $p "* ]] || out+=" $p"; done
  UPORTS=${out# }; [[ -n $UPORTS ]] || { bad "Enter at least one port"; return 1; }; }
ask_uports() { local v def=443,8080; [[ -f $DB ]] && { def=$(python3 $STATE/ports.py list 2>/dev/null | awk '{print $1}' | sort -un | paste -sd,); [[ -n $def ]] && info "Found in your panel: $def" || def=443,8080; }
  while :; do v=$(ask "4) User ports, comma between them ${D}[$def]${N}:"); ports_ok "${v:-$def}" && return; done; }

open_backup() {   # any .db / .db.gz of 3x-ui → $STATE/restore.db
  local t=$STATE/restore.db; ( umask 077; if gzip -t "$1" 2>/dev/null; then gzip -dc "$1"; else cat "$1"; fi > $t ) || return 1
  [[ $(sqlite3 $t "pragma integrity_check" 2>/dev/null) == ok && $(sqlite3 $t "select count(*) from sqlite_master where name in ('inbounds','settings')" 2>/dev/null) == 2 ]] || { rm -f $t; return 1; }; }
ask_backup() {   # BK=1 when a backup was read
  local f v n=0 list=(); BK=0
  while IFS= read -r f; do open_backup "$f" && { list+=("$f"); (( ++n >= 5 )) && break; }; done < <(find /root /home /tmp -maxdepth 2 -type f \( -name '*.db' -o -name '*.db.gz' \) -printf '%T@ %p\n' 2>/dev/null | sort -rn | cut -d' ' -f2- | head -15)
  rm -f $STATE/restore.db
  if (( n )); then info "Backups found on this server:"; for ((v=0; v<n; v++)); do printf "    ${B}%s${N}  %s ${D}%s${N}\n" $((v+1)) "${list[v]}" "$(date -r "${list[v]}" '+%F %H:%M')"; done
  else info "To use a backup, first copy it here from your own computer:"; info "scp x-ui.db root@$(my_ip):/root/"; fi
  while :; do v=$(ask "Backup number or path ${D}(Enter = no backup)${N}:"); [[ -z $v ]] && return
    [[ $v =~ ^[1-9]$ ]] && (( v <= n )) && v=${list[v-1]}
    [[ -s $v ]] && open_backup "$v" && { BK=1; return; }; bad "This is not a healthy 3x-ui backup"; done; }
plan_from_backup() {   # everything is read from the backup; only the two IPs are asked
  local p proto n k l; eval "$(python3 $STATE/backup.py $STATE/restore.db)" || return 1; l=$(XUI_DB=$STATE/restore.db python3 $STATE/ports.py list)
  title "Found in the backup"; info "The panel was on the ${B}$SIDE${N} server"; info "Panel port $BWEB · subscription port $BSUB"; info "Users $BUSERS · active $BACTIVE"
  while read -r p proto n k; do [[ -n $p ]] && info "User port ${B}$p${N} · $proto · $n users"; done <<<"$l"; [[ -n $BHOSTS ]] && info "Domains $BHOSTS"
  [[ -n $l ]] || { bad "No port with active users in this backup"; return 1; }
  yes_no "Is it right that the panel was on the $SIDE server?" Y || { [[ $SIDE == Iran ]] && SIDE=foreign || SIDE=Iran; ok "The panel goes to the $SIDE server"; }
  ask_iran; ask_foreign "2) "; l=$(awk '{print $1}' <<<"$l" | xargs); TPORT=443
  if [[ $SIDE == Iran ]]; then MODE=panel; else MODE=forward; l="$l $BWEB $BSUB"; for p in 443 9443 2083 10443 2087; do [[ " $l " == *" $p "* ]] || { TPORT=$p; break; }; done; fi
  ports_ok "$l" || return 1; RESTORED=1; HOSTS=$BHOSTS; WEB="$BWEB$BPATH"
  title "Plan"; info "Tunnel   $IRAN → $FOREIGN · Xray ${B}VLESS + REALITY${N} · port $TPORT"; info "Panel    3x-ui $PANEL_VER on the $SIDE server, with $BUSERS users"; info "Ports    $UPORTS"
  [[ -f $DB ]] && { warn "A panel already runs on this Iran server. $([[ $SIDE == Iran ]] && echo "Its users are REPLACED by the backup (a copy is kept)." || echo "It is switched off, not deleted.")"; yes_no "Go on?" n || return 1; }
  yes_no "Start?" Y; }

# ───────────────────────────── flows ─────────────────────────────
prepare_both() { core_install & local c=$!; foreign_prepare || return 1; wait $c; }      # side by side: both are mostly downloads
build_tunnel() {   # foreign side only; the Iran side is not touched yet
  run "Preparing both servers" prepare_both || die "Preparation failed"
  run "Checking the tunnel port from Iran" pick_ports || die "No port of the foreign server is reachable from Iran. Use another foreign server."; load_state
  if [[ $P2 != "$TPORT" ]]; then warn "Port $TPORT is busy on the foreign server or blocked on the way. Port $P2 works."; yes_no "Use $P2 as tunnel port?" Y || die "Stopped. Start again with another tunnel port."; TPORT=$P2; save_state; fi
  ok "Tunnel port $P2$([[ $P1 != "$P2" ]] && echo " · backup $P1")"
  run "Foreign: tunnel" foreign_setup || die "Foreign tunnel failed"; }
measure() { run "Testing the tunnel" python3 $STATE/tunnel.py measure; local rc=$?; show_paths
  (( rc == 0 )) || warn "No path is fully healthy. This foreign server/IP is probably filtered: prefer another one."; return $rc; }
iran_apply() {   # sends the user ports into the tunnel, in both modes
  if [[ $MODE == panel ]]; then run "Sending user ports into the tunnel" tunnel_apply; else run "Sending user ports into the tunnel" forward_apply; fi || die "Iran side failed"
  run "Opening user ports" iran_firewall; run "Watchdog (repairs by itself)" guards; }
final_test() { title "Test"; if [[ $MODE == panel ]]; then e2e_test; else forward_test; fi; }

setup() {
  title "New tunnel"; need_tools; local t0=$SECONDS new=0 BK; ask_backup; RESTORED=0; WEB=; HOSTS=
  if (( BK )); then plan_from_backup || { rm -f $STATE/restore.db; load_state; return; }
  else
    ask_iran; ask_foreign "2) "; ask_tport; ask_uports
    echo; printf "  ${B}5) Tunnel type${N}\n"; info "Xray ${B}VLESS + REALITY${N} · looks like a normal HTTPS website"
    info "Main path XHTTP on port $TPORT, backup path XTLS-Vision, IPv6 when both servers have it"
    info "$IRAN  →  $FOREIGN   user ports: $UPORTS"; yes_no "Build this tunnel?" Y || return
    if [[ -f $DB ]]; then MODE=panel; info "6) A panel already exists here: it stays with all users. They disconnect for some seconds."; yes_no "Continue?" Y || return
    elif yes_no "6) Install the 3x-ui panel on this Iran server?" Y; then MODE=panel; new=1
    else MODE=forward; info "No panel. The user ports go to the same ports of the foreign server (your panel there)."
      while [[ " $UPORTS " == *" $TPORT "* ]]; do bad "Port $TPORT is a user port, so the tunnel needs another one"; ask_tport; done; fi
  fi
  save_state; echo; foreign_login
  if (( BK )) && [[ $MODE == forward ]] && fx "test -f $DB"; then warn "A panel already runs on the foreign server. Its users are REPLACED by the backup (a copy is kept)."; yes_no "Go on?" n || { rm -f $STATE/restore.db; return; }; fi
  check_servers; title "Building"
  run "Speed tuning" bash $STATE/tuning.sh; build_tunnel
  measure || yes_no "Continue anyway?" n || { rm -f $STATE/restore.db; return; }
  if [[ $MODE == panel ]]; then
    if (( new || BK )); then
      forward_off; proxy_on; run "Installing the panel $PANEL_VER" panel_install || { proxy_off; die "Panel install failed"; }; proxy_off
      (( ! BK )) || run "Loading the users of the backup" load_backup || die "Backup could not be loaded"
      get_cert >>$LOG 2>&1; run "Preparing the panel" panel_configure || die "Panel setup failed"
    else run "Panel core" panel_install; fi
  elif (( BK )); then
    run "Foreign: panel with the users of the backup" foreign_panel || die "Panel on the foreign server failed"; rm -f $STATE/restore.db
    [[ -f $DB ]] && run "Switching off the old panel here" systemctl disable -q --now x-ui
  fi
  iran_apply; final_test && ok "Ready in $(( SECONDS-t0 )) seconds" || warn "Not perfect: run menu 2"; summary; }

change_foreign() {
  title "Change foreign server"; [[ -n $P2 ]] || { bad "No tunnel yet. Use 1."; return; }; need_tools
  (( AUTO )) || ask_foreign; foreign_login; check_servers
  yes_no "Move the tunnel to $FOREIGN? Users and links stay the same." Y || return
  cp -p $STATE/tunnel.json $STATE/tunnel.previous 2>/dev/null; build_tunnel     # users stay on the old server until the new one is tested
  if ! measure && ! yes_no "Switch anyway?" n; then [[ -f $STATE/tunnel.previous ]] && cp -p $STATE/tunnel.previous $STATE/tunnel.json; info "Nothing changed for users."; return; fi
  iran_apply; final_test && ok "Done" || warn "Not perfect: run menu 2"; (( WARP )) && info "Gemini fix was on: run menu 7 again for the new server."; true; }

check_fix() {
  title "Check & fix"; [[ -f $DB || -n $P2 ]] || { bad "Nothing installed yet. Use 1."; return; }; need_tools; local svc=x-ui; [[ $MODE == forward ]] && svc=vpn-forward
  systemctl is-active -q $svc && ok "Iran service is running" || run "Iran service was off: starting" systemctl restart $svc
  if [[ ! -f $STATE/tunnel.json || -z $FOREIGN ]]; then
    warn "This tunnel was not made by this script."; e2e_test && ok "It works, so nothing was changed." || info "To build a new tunnel use 1."; return; fi
  run "Opening user ports" iran_firewall
  if ! fx true 2>/dev/null; then
    if curl -s -o /dev/null --max-time 8 https://github.com; then bad "Foreign server $FOREIGN does not answer: it is off, blocked or reinstalled."; else bad "Iran's international internet is down. The servers are not the problem; wait."; return 1; fi
    (( AUTO )) || foreign_login; fi
  ok "Foreign server answers"
  fx 'systemctl is-active -q xray' && ok "Foreign tunnel is running" || run "Foreign tunnel was off: starting" fx 'systemctl restart xray && sleep 2 && systemctl is-active -q xray'
  final_test && { ok "Everything works. Nothing was restarted."; summary; return 0; }
  warn "There is a problem: looking for healthy paths"
  run "Xray core" core_install; if ! measure; then build_tunnel; measure || bad "Still no healthy path. Change the foreign server (menu 3)."; fi
  iran_apply; final_test && ok "Fixed" || { bad "Not fixed"; info "Usually the foreign IP is filtered: menu 3 with another server."; }; summary; }

menu_cert() {   # real certificate for the panel; users are not disconnected
  title "Panel certificate"; [[ -f $DB ]] || { bad "No panel on this Iran server. If it is on the foreign server, type x-ui there and choose SSL."; return; }; need_tools; local k v d me; me=${IRAN:-$(my_ip)}
  info "Port 80 of this server must be free and open to the internet."
  printf "\n  ${B}1${N}  For a domain ${D}(90 days, renews itself)${N}\n  ${B}2${N}  For the IP $me ${D}(6 days, renews itself)${N}\n\n"; k=$(ask "Choose:")
  case $k in
    1) v=$(ask "Domain:"); v=${v,,}; v=${v#http*://}; v=${v%%[/:]*}; [[ $v =~ ^[a-z0-9-]+(\.[a-z0-9-]+)+$ ]] || { bad "Not a domain"; return; }
       d=$(getent ahostsv4 "$v" | awk 'NR==1{print $1}'); [[ $d == "$me" ]] || { bad "$v points to '${d:-nothing}'. Point it to $me first (Cloudflare: grey cloud)."; return; } ;;
    2) v=$me ;;
    *) return ;; esac
  if run "Getting the certificate for $v" cert_issue "$v"; then [[ $k == 1 ]] && DOMAIN=$v || DOMAIN=; save_state; run "Giving it to the panel" cert_use "$v"; summary
  else bad "Not issued. Usually port 80 is closed, or Let's Encrypt cannot reach this server. The panel keeps its old certificate."; fi; }
menu_google() {
  title "Gemini / YouTube fix"; [[ $MODE == panel && -f $STATE/tunnel.json ]] || { bad "This works only with the panel on the Iran server"; return; }
  info "Sends only Google sites through free Cloudflare WARP."; yes_no "Go on (this accepts Cloudflare's WARP terms)?" Y || return
  fx true 2>/dev/null || foreign_login; if run "Google exit" google_exit; then WARP=1; save_state; ok "Gemini and YouTube use a clean exit now"; else warn "No better exit was found. Nothing changed."; fi; }

load_backup() { [[ -f $DB ]] && save_db restore; systemctl stop x-ui; rm -f $DB-wal $DB-shm; mkdir -p /etc/x-ui; install -m600 $STATE/restore.db $DB && rm -f $STATE/restore.db; }
restore_db() { local BWEB BPATH BHOSTS SIDE BSUB BUSERS BACTIVE
  open_backup "$1" || { bad "This is not a healthy 3x-ui backup"; return 1; }; eval "$(python3 $STATE/backup.py $STATE/restore.db)"
  info "$BUSERS users, $BACTIVE active"; yes_no "Replace the users of this panel with the backup? (a copy is kept)" Y || { rm -f $STATE/restore.db; return; }
  UPORTS=$(XUI_DB=$STATE/restore.db python3 $STATE/ports.py list | awk '{print $1}' | sort -un | xargs); RESTORED=1; HOSTS=$BHOSTS; save_state
  run "Loading the users" load_backup || die "Backup could not be loaded"; get_cert >>$LOG 2>&1; run "Preparing the panel" panel_configure || die "Panel setup failed"; iran_apply; final_test; summary; }
tg() { curl -s --max-time 40 --socks5-hostname 127.0.0.1:10808 "https://api.telegram.org/$1"; }
menu_restore() {
  title "Users from a backup"; [[ -f $DB && -f $STATE/tunnel.json ]] || { bad "First build the tunnel with a panel (menu 1)"; return; }
  info "Put the file on this server, or forward it to your backup bot."
  local f id fp; f=$(ask "Path of .db / .db.gz (Enter = take it from the bot):")
  if [[ -z $f ]]; then [[ -f /etc/xui-tg-backup.conf ]] || { bad "Telegram is not set yet (menu 6)"; return 1; }; . /etc/xui-tg-backup.conf
    info "Forward the backup file to the bot now."; pause
    id=$(tg "bot$TOKEN/getUpdates?limit=100&offset=-20" | python3 -c "import json,sys;r=json.load(sys.stdin).get('result',[]);d=[u['message']['document']['file_id'] for u in r if str(u.get('message',{}).get('chat',{}).get('id'))=='$CHAT_ID' and 'document' in u['message']];print(d[-1] if d else '')")
    [[ -n $id ]] || { bad "No file found in the bot"; return 1; }; fp=$(tg "bot$TOKEN/getFile?file_id=$id" | python3 -c "import json,sys;print(json.load(sys.stdin)['result']['file_path'])"); f=$STATE/from-telegram.${fp##*.}; tg "file/bot$TOKEN/$fp" > $f; fi
  [[ -s $f ]] || { bad "File not found"; return 1; }; restore_db "$f"; rm -f $STATE/from-telegram.*; }
menu_tg() {
  title "Telegram: hourly backup"; [[ -f $DB ]] || { bad "No panel on this server"; return; }; info "Make a bot in @BotFather and press /start in it first."; local t c
  while :; do t=$(ask "Bot token (Enter = cancel):"); [[ -z $t ]] && return; t=$(grep -oE '[0-9]{8,12}:[A-Za-z0-9_-]{30,}' <<<"$t"); [[ -n $t && $(tg "bot$t/getMe") == *'"ok":true'* ]] && break; bad "Token not accepted"; done
  while :; do c=$(ask "Your numeric ID (from @userinfobot):"); [[ $c =~ ^[0-9]{5,15}$ ]] && break; bad "Numbers only"; done
  (umask 077; printf 'TOKEN=%s\nCHAT_ID=%s\n' "$t" "$c" > /etc/xui-tg-backup.conf); guards; run "First backup" /usr/local/bin/xui-tg-backup || warn "Not sent. Did you press /start in the bot?"; }
summary() { title "Summary"; local ip=${IRAN:-$(my_ip)}; info "Tunnel   $ip → $FOREIGN · port $P2 · VLESS + REALITY"
  if [[ $MODE == forward ]]; then info "Ports    $UPORTS → same ports on the foreign server"; [[ -n $WEB ]] && info "Panel    https://$ip:$WEB  (on the foreign server)" || info "In user links the address is $ip"
  elif [[ -f $DB ]]; then user_ports; info "Panel    https://${DOMAIN:-$ip}:$(setting webPort)$(setting webBasePath)"
    [[ $(setting webCertFile) == */self/* ]] && info "The browser shows a warning until you get a certificate: menu 4"; fi
  if (( RESTORED )); then info "Login    the same user and password as in the backup"
  elif [[ $MODE == panel && -f /etc/x-ui/install-result.env ]]; then ( . /etc/x-ui/install-result.env; info "Login    ${XUI_USERNAME:-?} / ${XUI_PASSWORD:-?}   (first login, change it in the panel)" ); fi
  [[ -n $HOSTS ]] && warn "Point these DNS records to $ip (Cloudflare: grey cloud): $HOSTS"; true; }

main_menu() { while :; do banner; load_state
    [[ -n $P2 ]] && printf "  ${D}Tunnel${N} %b ${D}→${N} %s\n" "$(curl -s -o /dev/null --max-time 5 --socks5-hostname 127.0.0.1:10808 https://cp.cloudflare.com/generate_204 && echo "${G}● connected${N}" || echo "${R}● down${N}")" "$FOREIGN"
    printf "\n  ${B}1${N}  New tunnel ${D}(with or without a backup)${N}\n  ${B}2${N}  Check & fix ${D}(automatic)${N}\n  ${B}3${N}  Change foreign server ${D}(users stay)${N}\n  ${B}4${N}  Panel certificate ${D}(domain or IP)${N}\n  ${B}5${N}  Bring users from a backup\n  ${B}6${N}  Telegram backup ${D}(every hour)${N}\n  ${B}7${N}  Gemini / YouTube fix\n  ${B}0${N}  Exit\n\n"
    case "$(ask "Choose:")" in 1) setup; pause ;; 2) check_fix; pause ;; 3) change_foreign; pause ;; 4) menu_cert; pause ;; 5) menu_restore; pause ;; 6) menu_tg; pause ;; 7) menu_google; pause ;; 0|q) exit 0 ;; esac; done; }

[[ -n ${VPN_LIB:-} ]] && return 0 2>/dev/null      # tests load the functions only
[[ $EUID -eq 0 ]] || { echo "Run as root (sudo -i)."; exit 1; }
command -v apt-get >/dev/null || { echo "Ubuntu or Debian is needed."; exit 1; }
self_install; load_state; write_parts; printf '%s\n' "$TUNING" > $STATE/tuning.sh
case "${1:-}" in fix) check_fix ;; "") main_menu ;; *) echo "vpn [fix]" ;; esac
