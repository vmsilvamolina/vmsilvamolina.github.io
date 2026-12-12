# Lab: Docker Host Hardening After the runc and Copy Fail Escapes

Post: [/docker-host-hardening-container-escapes/](/docker-host-hardening-container-escapes/) (`_posts/2026/2026-12-03-docker-host-hardening-container-escapes.md`)

Runs locally in a throwaway **Lima** VM (`dockerlab`, Ubuntu 24.04, no host mounts). Colima and the Mac's Docker are not touched. No cloud resources, no cost.

**Arch caveat:** the Mac is arm64, so the VM is arm64. The post's `socketcall` / `int $0x80` gap is amd64-only and cannot be tested here.

## Run

```bash
scripts/00-vm-up.sh            # create + start VM
scripts/10-install-docker.sh   # docker-ce + containerd.io from Docker's apt repo
scripts/20-inventory.sh        # Step 1: versions, runc source package, kernel, AF_ALG config
scripts/30-af-alg.sh           # Copy Fail profile layering (harmless socket-open test)
scripts/40-workload.sh         # Step 4 + Step 6: hardened run/compose, /proc/self/status checks
scripts/50-userns.sh           # Step 3: daemon.json + userns-remap side effects
scripts/60-exposure.sh         # socket exposure checks + Docker Bench baseline
# optional, needs interactive login first:
#   limactl shell --workdir / dockerlab sudo docker login dhi.io
scripts/65-dhi.sh              # Step 5: DHI user/shell + Trivy comparison
scripts/70-rootless.sh         # rootless mode (disables rootful daemon; run last)
scripts/90-teardown.sh         # delete VM
```

Output lands in `results/NN-*.txt` (gitignored).

## Claims to verify

| # | Post claim | Script | Result |
|---|---|---|---|
| 1 | `SecurityOptions` lists apparmor, seccomp builtin, cgroupns | 20 | PASS — `name=apparmor,profile=default` (post updated with exact output) |
| 2 | On apt installs runc comes from `containerd.io`; `runc --version` may differ from Engine notes | 20 | PASS — containerd.io 2.4.2 ships runc 1.5.3; `dpkg -S` → containerd.io |
| 3 | Default container: AF_ALG socket → `PermissionError [Errno 1]` | 30 | PASS — Errno 1 |
| 4 | `seccomp=unconfined`: AppArmor `deny network alg` still blocks | 30 | PASS — Errno 13 (AppArmor); errno identifies the layer |
| 5 | No profiles at all: AF_ALG opens | 30 | PASS — opens |
| 6 | `--cap-drop ALL --read-only` don't block AF_ALG | 30 | PASS — blocked only by default seccomp |
| 7 | Hardened container: NoNewPrivs 1, Seccomp 2, CapEff 0, `docker-default (enforce)`, read-only rootfs | 40 | PASS |
| 8 | Post's `docker run` and Compose examples work as written | 40 | PASS (python:3.13-slim stand-in) — HTTP 200 on 127.0.0.1, compose inspect matches |
| 9 | userns-remap: `dockremap`, `/var/lib/docker/<uid>.<gid>/`, images hidden, uid_map `0 231072 65536` | 50 | PARTIAL — range was 100000 (from /etc/subuid), not 231072; images 2→0; uid_map `0 100000 65536` |
| 10 | userns-remap incompatible with `--network=host`, `--pid=host`, `--privileged`; `mknod` blocked | 50 | PASS — exact daemon errors captured; `--userns=host` works |
| 11 | userns-remap does not stop AF_ALG (my read) | 50 | PASS — AF_ALG opens with profiles off under userns-remap |
| 12 | docker.sock detection one-liner finds a mounted socket | 60 | PASS |
| 13 | Docker Bench maps to CIS 1.6.0 | 60 | PASS — 86 checks, 35 PASS / 22 WARN, "Based on CIS 1.6.0" |
| 14 | DHI runtime image: no shell, non-root; Trivy delta vs `python:3.13` | 65 | PASS — runtime UID 65532, no sh; -dev runs as root (User=0); Trivy 0.77.0 HIGH+CRIT: python:3.13 414, -slim 59, DHI 22 |
| 15 | Rootless: daemon + containers run as user; slirp4netns not shipped; AF_ALG still reachable without profiles (my read) | 70 | PASS + NEW FINDING — rootless has no AppArmor (`rootlesskit (unconfined)`), seccomp=unconfined alone opens AF_ALG; gvisor-tap-vsock confirmed |

## Screenshots (prefix `Docker_Hardening_`)

Terminal renders from `results/*.txt` (`freeze`):
01 inventory, 02 AF_ALG matrix, 03 in-container checks, 04 userns uid_map + incompatibilities, 05 rootless uid view, 06 Trivy DHI vs community.
