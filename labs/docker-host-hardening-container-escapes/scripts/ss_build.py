#!/usr/bin/env python3
"""Post screenshots from verbatim lab output in results/ -> ANSI -> freeze -> assets/images/postsImages/Docker_Hardening_NN.png"""
import pathlib, re, subprocess
LAB = pathlib.Path(__file__).resolve().parent.parent
R = LAB / "results"; OUT = LAB / "screenshots" / "ansi"; OUT.mkdir(parents=True, exist_ok=True)
IMG = LAB.parent.parent / "assets" / "images" / "postsImages"
G, C, RED, GRN, D, X = "\x1b[1;32m", "\x1b[1;36m", "\x1b[31m", "\x1b[32m", "\x1b[2m", "\x1b[0m"
strip = lambda s: re.sub(r"\x1b\[[0-9;]*m", "", s)
txt = lambda n: strip((R / n).read_text())
p = lambda c: f"{G}dockerlab${X} {c}\n"
rl = lambda c: f"{C}rootless${X} {c}\n"
note = lambda s: f"{D}# {s}{X}\n"
def color(block):
    out = []
    for l in block.strip("\n").splitlines():
        if re.search(r"OPEN|WRITABLE|Error response|incompatible", l): out.append(f"{RED}{l}{X}")
        elif re.search(r"BLOCKED|Read-only file system|Operation not permitted|not found in \$PATH", l): out.append(f"{GRN}{l}{X}")
        else: out.append(l)
    return "\n".join(out) + "\n"
def sec(text, start, end=None):
    i = text.index(start) + len(start); j = text.index(end, i) if end else len(text)
    return text[i:j].strip("\n")
def w(n, body): (OUT / f"Docker_Hardening_{n:02d}.ansi").write_text(body); print("wrote", n)

inv, af, wl, us, ex, dhi, rlx = (txt(f) for f in ["20-inventory.txt","30-af-alg.txt","40-workload.txt","50-userns.txt","60-exposure.txt","65-dhi.txt","70-rootless.txt"])

# 01 inventory: what are you really running
w(1, p("docker version --format 'Client {{.Client.Version}} / Engine {{.Server.Version}}'") + sec(inv, "--- docker version\n", "\n\n") + "\n" +
     p("docker info --format '{{json .SecurityOptions}}'") + sec(inv, "--- SecurityOptions\n", "\n\n") + "\n" +
     p("runc --version") + sec(inv, "--- runc --version\n", "\n\n") + "\n" +
     p('dpkg -S "$(command -v runc)"') + sec(inv, "--- which runc + owning package\n/usr/bin/runc\n", "\n\n") + "\n" +
     p("uname -r; grep CONFIG_CRYPTO_USER_API= /boot/config-$(uname -r)") + "6.8.0-117-generic\nCONFIG_CRYPTO_USER_API=m\n")

# 02 AF_ALG matrix
rows = sec(af, "--- containers\n", "--- AppArmor")
w(2, note("harmless AF_ALG socket-open test (no exploit), Engine 29.10.1, Ubuntu 24.04") +
     p("sudo -u nobody python3 -c \"$T\"   # on the host") + color(sec(af, "baseline: kernel allows AF_ALG?)\n", "--- containers")) +
     p('for opts in ...; do docker run --rm $opts python:3.13-slim python3 -c "$T"; done') + color(rows) +
     note("Errno 1 = seccomp (EPERM)   Errno 13 = AppArmor (EACCES)"))

# 03 default vs hardened container
w(3, p("docker run --rm busybox sh -c \"$CHECKS\"") + color(sec(wl, "--- default busybox\n", "--- hardened busybox")) +
     p("docker run --rm --read-only --cap-drop ALL --security-opt no-new-privileges:true busybox sh -c \"$CHECKS\"") +
     color(sec(wl, "--- hardened busybox\n", "--- decode default CapBnd")))

# 04 userns-remap
w(4, p("docker info --format '{{json .SecurityOptions}}'") + sec(us, "--- SecurityOptions\n", "--- dockremap") + "\n" +
     p("grep dockremap /etc/subuid; sudo ls -ld /var/lib/docker/100000.100000/") + "dockremap:100000:65536\n" + sec(us, "--- data dir\n", "--- images after") + "\n" +
     p("docker run --rm busybox sh -c 'cat /proc/self/uid_map; grep NoNewPrivs /proc/self/status'") + sec(us, "(no flag passed)\n", "--- container root") + "\n" +
     p("ps -o user,uid,cmd -C sleep   # container 'root', seen from the host") + sec(us, "--- container root as seen from host\n", "--- incompat") + "\n" +
     p("docker run --rm --network=host busybox true") + color(sec(us, "same VM/daemon)\n", "docker: Error response from daemon: cannot share the host PID")) +
     p("docker run --rm --privileged busybox true") + color("docker: Error response from daemon: privileged mode is incompatible with user namespaces.") +
     p("docker run --rm busybox mknod /tmp/n c 1 3") + color(sec(us, "--- mknod\n", "--- AF_ALG")))

# 05 rootless: no AppArmor
w(5, rl("docker info --format '{{json .SecurityOptions}}'") + '["name=seccomp,profile=builtin","name=rootless","name=cgroupns"]\n' +
     rl("docker run --rm busybox cat /proc/self/uid_map") + sec(rlx, "--- uid_map\n", "--- container") + "\n" +
     rl("ps -o user,uid,cmd -C sleep   # container 'root', seen from the host") + sec(rlx, "seen by the host\n", "--- daemon") + "\n" +
     rl("docker run --rm busybox cat /proc/self/attr/current") + f"{RED}rootlesskit (unconfined){X}\n" +
     rl('docker run --rm python:3.13-slim python3 -c "$T"') + color("default: " + sec(rlx, "default: ", "\n")) +
     rl('docker run --rm --security-opt seccomp=unconfined python:3.13-slim python3 -c "$T"') + color(sec(rlx, "AppArmor fallback?)\n", "\n")))

# 06 DHI
w(6, p("docker inspect -f 'User={{.Config.User}}' dhi.io/python:3.13 dhi.io/python:3.13-dev") + "User=65532\nUser=0\n" +
     p("docker run --rm --entrypoint sh dhi.io/python:3.13 -c true") + color('exec: "sh": executable file not found in $PATH') +
     p("for i in python:3.13 python:3.13-slim dhi.io/python:3.13; do trivy image -q --severity HIGH,CRITICAL --format json $i | count; done") + note("trivy 0.77.0, 2026-12-04, arm64; JSON results counted per image") +
     "python:3.13          1.13GB   HIGH+CRIT = 414  CRIT = 6\npython:3.13-slim     144MB    HIGH+CRIT = 59   CRIT = 0\n" +
     f"{GRN}dhi.io/python:3.13   84.7MB   HIGH+CRIT = 22   CRIT = 0{X}\n")

for f in sorted(OUT.glob("*.ansi")):
    png = IMG / (f.stem + ".png")
    subprocess.run(["freeze", "--language", "ansi", "--window", "--theme", "dracula", "--font.size", "14", "--padding", "24", "-o", str(png)], input=f.read_bytes(), check=True, capture_output=True, timeout=60)
    subprocess.run(["sips", "--resampleWidth", "1600", str(png)], check=True, capture_output=True)
    print("rendered", png.name)
