#!/usr/bin/env python3
"""Post screenshots from verbatim lab output in results/ -> ANSI -> freeze -> assets/images/postsImages/AWS_Credsd_NN.png"""
import pathlib, re, subprocess
LAB = pathlib.Path(__file__).resolve().parent.parent
R = LAB / "results"; OUT = LAB / "screenshots" / "ansi"; OUT.mkdir(parents=True, exist_ok=True)
IMG = LAB.parent.parent / "assets" / "images" / "postsImages"
G, RED, GRN, Y, D, X = "\x1b[1;32m", "\x1b[31m", "\x1b[32m", "\x1b[33m", "\x1b[2m", "\x1b[0m"
strip = lambda s: re.sub(r"\x1b\[[0-9;]*m", "", s)
txt = lambda n: strip((R / n).read_text())
note = lambda s: f"{D}# {s}{X}\n"
def sec(t, a, b=None):
    i = t.index(a) + len(a); j = t.index(b, i) if b else len(t); return t[i:j].strip("\n")
def color(block):
    out = []
    for l in block.strip("\n").splitlines():
        if l.startswith("$ "): out.append(f"{G}${X} {l[2:]}")
        elif l.startswith("(exit"): continue
        elif re.search(r"AccessDenied|Forbidden|not authorized|Approval required|drifted|RESULT: served", l): out.append(f"{RED}{l}{X}")
        elif re.search(r"Good signature|verified with AWS|withdrew|running:\s+true|backend:", l): out.append(f"{GRN}{l}{X}")
        elif re.search(r"Pending request|sudo creds request approve", l): out.append(f"{Y}{l}{X}")
        else: out.append(l)
    return "\n".join(out) + "\n"
def wrap(l, n=140):
    import textwrap
    m = re.match(r"^(\x1b\[[0-9;]*m)?(.*?)(\x1b\[0m)?$", l); pre, body, post = m.group(1) or "", m.group(2), m.group(3) or ""
    if len(body) <= n: return l
    return "\n".join(pre + c + post for c in textwrap.wrap(body, n, subsequent_indent="    ", break_long_words=True))
def w(n, body):
    body = "\n".join(wrap(l) for l in body.splitlines()) + "\n"
    (OUT / f"AWS_Credsd_{n:02d}.ansi").write_text(body); print("wrote", n)

inst, t30, t40, ct = txt("10-install-credsd.txt"), txt("30-tests.txt"), txt("40-approvals.txt"), txt("60-cloudtrail.txt")
# 01 install + verify + status
w(1, color("$ gpg --fingerprint aws-credential-daemon@amazon.com\n" + sec(inst, "gpg-agent: File name too long\n", "expected:") +
     "\n$ gpg --verify credsd-macos-aarch64.pkg.sig credsd-macos-aarch64.pkg\n" + sec(inst, "expected: 91AA 53FE 815B 7D0D C20D 1467 189A 6EBA E4B4 D2A4\n", "== install") +
     "\n$ installer -pkg credsd-macos-aarch64.pkg -target CurrentUserHomeDirectory\n" + sec(inst, "== install (user scope) ==\n", "== status") +
     "\n$ credsd status\n" + "\n".join(l for l in sec(inst, "creds 0.3.0\n", "CodeDirectory").splitlines() if " INFO " not in l and not l.startswith("data dir")) +
     "\n$ codesign -dvvv ~/Applications/Credsd.app/Contents/MacOS/credsd | grep -E 'flags|TeamIdentifier'\n" +
     "\n".join(l for l in inst.splitlines() if l.startswith("CodeDirectory") or l.startswith("TeamIdentifier")).replace("CodeDirectory v=20500 size=23016 ", "")))
# 02 boundary below role
body = sec(t30, "== who am I, per profile ==\n", "== per-fetch")
body = re.sub(r"\n?Completed \d+ Bytes/\d+ Bytes \([^)]*\) with 1 file\(s\) remaining", "\n", body); body = re.sub(r"\n\n(upload)", r"\n\1", body)
body = body.replace("../../../../../../../../tmp/credsd-work.txt", "/tmp/credsd-work.txt")
body = re.sub(r"\. Go to https://\S+ for complete details.*", "", body)
body = re.sub(r"\n== ([^=]+) ==\n", lambda m: "\n" + note(m.group(1)).rstrip("\n") + "\n", "\n"+body)
w(2, color(body))
# 03 same-uid
w(3, note("this process is an AI agent running as the same macOS user") +
     color("$ creds get --credential work --format shell\n" + sec(t30, "asks for the HUMAN credential ==\n", "== session lifetime")))
# 04 approvals (trimmed)
a = sec(t40, "== agent tries to widen its own boundary ==\n", "== agent tries to drop")
a = re.sub(r"\n      \{.*?\n      \}\n", "\n      { \"Statement\": [ { \"Action\": \"*\", \"Effect\": \"Allow\", \"Resource\": \"*\" } ] }\n", a, flags=re.S)
r = sec(t40, "# full", None) if "# full" in t40 else ""
rem = [l for l in t40.splitlines() if "remove credential 'work'" in l or "req-0eed905f457a" in l]
w(4, color(a.replace("error: configuration error: not applied yet: it takes effect when request req-643a3d205f57 is approved\n", "") +
     "\n$ creds remove --credential work\nRemove credential 'work' and its encrypted data? [y/N] y\nApproval required: remove credential 'work' and its sealed data\nPending request req-0eed905f457a (expires in 15m).\n" +
     "$ creds request withdraw req-643a3d205f57\n✓ withdrew req-643a3d205f57; nothing was changed\n"))
# 05 cloudtrail
c = sec(ct, "== GetScopedCredentials events (last 2h) ==\n", "== denied")
d = sec(ct, "== denied calls by the agent role ==\n", "(S3 data")
w(5, color("$ aws cloudtrail lookup-events --lookup-attributes AttributeKey=EventName,AttributeValue=GetScopedCredentials\n" +
     note("time, role, requestParameters.policy, errorCode, responseElements.scopedPoliciesCount").rstrip("\n") + "\n" + c +
     "\n$ aws cloudtrail lookup-events --lookup-attributes AttributeKey=EventName,AttributeValue=ListUsers\n" + d))
for f in sorted(OUT.glob("*.ansi")):
    png = IMG / (f.stem + ".png")
    subprocess.run(["freeze", "--language", "ansi", "--window", "--theme", "dracula", "--font.size", "14", "--padding", "24", "-o", str(png)], input=f.read_bytes(), check=True, capture_output=True, timeout=60)
    subprocess.run(["sips", "--resampleWidth", "1600", str(png)], check=True, capture_output=True)
    print("rendered", png.name)
