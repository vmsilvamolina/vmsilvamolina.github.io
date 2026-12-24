---
title: 'Docker Host Hardening After the runc and Copy Fail Escapes'
author: Victor Silva
date: 2026-12-03T21:11:01+00:00
layout: post
permalink: /docker-host-hardening-container-escapes/
excerpt: "runc escapes and Copy Fail proved containers share one kernel. Map each 2025-2026 CVE to the Docker control that stops it, then harden a Docker 29 host."
categories:
  - Security
  - DevOps
tags:
  - docker
  - docker-security
  - container-escape
  - runc
  - copy-fail
  - rootless-docker
  - seccomp
  - docker-hardened-images
---

Docker host hardening usually gets treated as a checklist: drop capabilities, add `--read-only`, run as non-root, done. Then a year like the last one happens. Between November 2025 and November 2026 we got three runc escapes in one disclosure, a Linux kernel bug that a default container could reach without any extra privilege, a checkpoint/restore escape, and an authorization bypass in the Engine itself. Each one was stopped by a different control. Some of the controls on that checklist did nothing against some of them.

That mismatch is what this post is about. I'll go through the CVEs, build a table of which control actually helps against which bug, and then harden a Docker Engine 29.x host on Ubuntu 24.04 step by step, checking the result from inside a container. I ran every step in a throwaway Ubuntu 24.04 VM with Docker Engine 29.10.1, and the output you'll see below is what I got there. One limitation: the VM was arm64 (it ran on a Mac), so the amd64-only `socketcall` gap I describe later is something I took from Docker's write-up, not something I reproduced. One result surprised me, and it changed the table further down.

## Why "the container" is the wrong unit to harden

A container is a process with namespaces, cgroups and some filters applied. Three things stay shared with the host, and every escape from the last year abuses one of them:

- **The kernel.** Every container on the host makes syscalls into the same kernel. A kernel bug reachable through an allowed syscall is a host bug.
- **runc, running as root, during setup.** Before your entrypoint starts, runc is busy as root on the host: bind-mounting `/dev/null` over masked paths, writing LSM labels and sysctls into `/proc`. Anything the container image can influence during that window is attack surface.
- **The page cache.** File contents read from disk live in memory once, shared by every process that maps the file. Image layers shared between containers are no exception.

So the useful question is "which layer does this control sit in, and which layer did the bug live in?" The rest of the post keeps coming back to that.

## The CVEs that matter for a Docker host

### The runc trio (November 2025)

On November 5, 2025, runc published three advisories together:

- [CVE-2025-31133](https://github.com/opencontainers/runc/security/advisories/GHSA-9493-h29p-rfm2): runc hides sensitive paths (`maskedPaths`) by bind-mounting the container's `/dev/null` over them, and it didn't check that `/dev/null` was really `/dev/null`. A race that swaps it for a symlink gives the container an arbitrary bind-mount onto targets like `/proc/sys/kernel/core_pattern` (escape) or `/proc/sysrq-trigger` (host DoS). If `/dev/null` is simply deleted, masking is skipped silently and paths like `/proc/kcore` stay visible.
- [CVE-2025-52565](https://github.com/opencontainers/runc/security/advisories/GHSA-qw9x-cqr3-wc7r): the same class of race, through the `/dev/console` bind-mount.
- [CVE-2025-52881](https://github.com/opencontainers/runc/security/advisories/GHSA-cgrx-mc8f-2prm): runc's own writes to `/proc` (LSM labels, sysctls) can be redirected to other procfs files by a container with racing shared mounts. That one also bypasses LSM labeling, which matters later in the table. The `opencontainers/selinux` library was affected too (fixed in 1.13.0).

Fixed in runc **1.2.8, 1.3.3 and 1.4.0-rc.3**. The 1.1.x branch is end of life and didn't get a fix. The detail that changed how I think about build machines: all three can be triggered through `docker buildx build` with a crafted Dockerfile using custom shared mounts. If your CI runner builds Dockerfiles from pull requests, it's in scope even if it never "runs" an untrusted container. The [CNCF technical overview](https://www.cncf.io/blog/2025/11/28/runc-container-breakout-vulnerabilities-a-technical-overview/) is a good longer read.

### Copy Fail, CVE-2026-31431 (April 2026)

This is the one I'd point people to if they think a default container is a sandbox. Copy Fail is a Linux kernel bug in the AF_ALG crypto socket interface (`algif_aead`). An unprivileged process that can open an AF_ALG socket can make controlled writes into the page cache. Because the page cache is shared across the host, the tampered contents show up for every process and container that maps the same file. The obvious path to root is corrupting a setuid binary.

A container with Docker's defaults needed no extra privileges to reach it. The real fix is a kernel update, but Docker also changed its default profiles, and the [Docker blog post on the mitigation](https://www.docker.com/blog/mitigating-cve-2026-31431-copy-fail-in-docker-engine) is worth reading for how messy that was:

- **Engine 29.4.2** blocked `socketcall(2)` entirely. That broke 32-bit binaries.
- **Engine 29.4.3** reverted that. The default seccomp profile now inspects the first argument of `socket(2)` and denies `AF_ALG`.
- seccomp can't see the address family when the call goes through `socketcall(2)`, because the arguments sit behind a pointer, and on amd64 any process can reach `socketcall` via `int $0x80`. So 29.4.3 also added `deny network alg,` to the AppArmor profile and an SELinux module denying `alg_socket`. The SELinux part only applies if the daemon runs with `--selinux-enabled`, which isn't the default.

The consequence: on a host with no AppArmor and no SELinux, Docker's mitigation has a hole in it, and only the kernel patch closes it. Docker also says not to "fix" 32-bit breakage with `seccomp=unconfined`.

### runc CVE-2026-119101 (November 2026)

Published on November 12, [GHSA-g2c3-j8g3-7gpw](https://github.com/opencontainers/runc/security/advisories/GHSA-g2c3-j8g3-7gpw) affects checkpoint and restore. A malicious image uses symlinks to build a CRIU external-mount key containing `]:`, and on `runc restore` CRIU can bind-mount a host path into the container read-write. You need checkpoint **and** restore of an untrusted image for this to matter, which most Docker hosts never do. Fixed in runc 1.3.7, 1.4.4, 1.5.3 and 1.6.0-rc.2, plus CRIU 4.3.1 for the root cause. crun had the same bug (CVE-2026-115520).

### CVE-2026-34040: the AuthZ bypass

[CVE-2026-34040](https://nvd.nist.gov/vuln/detail/cve-2026-34040) is less exotic. The Engine didn't forward request bodies of 1 MB or larger to AuthZ plugins, so padding a request was enough to skip the plugin's decision. It's an incomplete fix of CVE-2024-41110 and was fixed in Engine 29.3.1. If you don't use AuthZ plugins you're not affected, but the lesson stands: an AuthZ plugin in front of a reachable Docker socket is a thin wall.

## Which control stops what

This is the table I wish I'd had in November. "Advisory" means the vendor advisory says so. "Lab" means I tested it with the harmless AF_ALG socket test from Step 6. Cells marked *(my read)* are my reasoning from how the bug works; nobody states them and I couldn't test them safely.

| Control | runc 2025 trio | Copy Fail | CVE-2026-119101 | AuthZ bypass / exposed socket |
|---|---|---|---|---|
| Patch runc | Fixes | No effect | Fixes | No effect |
| Patch kernel | No effect | **The real fix** | No effect | No effect |
| Engine ≥ 29.4.3 seccomp + AppArmor/SELinux | Partial: AppArmor blocks most `/proc` writes, but -52881 bypasses LSM labels | Blocks AF_ALG; seccomp alone leaves the `socketcall` path open | No | No |
| userns-remap | Blocks most of the serious impact of -31133 (advisory) | No: with the profiles off, the AF_ALG socket opens under userns-remap too (lab) | No | No |
| Rootless Docker | Fully mitigates -52881 privilege escalation (advisory) | No, and it **loses the AppArmor fallback**: rootless containers run AppArmor-unconfined, so seccomp is the only Docker-side layer (lab) | Restore isn't available rootless (CRIU needs root) | Socket belongs to one user |
| `no-new-privileges` + non-root user | Recommended mitigation without userns (advisory) | Weakens the setuid path inside the container, not the page-cache write *(my read)* | No | No |
| Read-only root filesystem | Not cited | No: the page cache changes, not the disk *(my read)* | No | No |
| `--cap-drop ALL` | Defense in depth only | No: AF_ALG needs no capabilities (lab: with `--cap-drop ALL --read-only` the socket was still blocked only because the default seccomp profile was on) | No | No |
| No untrusted images or Dockerfiles; isolated build hosts | Primary advisory guidance | Helps | Primary advisory guidance | n/a |
| No TCP 2375, TLS or SSH only, no `docker.sock` mounts | n/a | n/a | n/a | **Primary** |

Two rows deserve a second look. Read-only rootfs and `cap-drop ALL` are on every hardening checklist, and they're still worth doing, but against Copy Fail they do nothing. If your only evidence that a host is hardened is a `docker run` line full of flags, this table says you might be wrong.

The rootless row is the one I didn't expect. I went in assuming rootless was strictly better than rootful. Against the runc bugs it is. Against a kernel bug like Copy Fail, a rootless container has one fewer Docker-side layer in front of the kernel than a rootful one on Ubuntu, because the AppArmor profile isn't applied at all. That doesn't make rootless the wrong choice. It means the kernel patch matters even more there.

## Prerequisites

- An Ubuntu 24.04 VM you can break. Use a throwaway one for anything involving `seccomp=unconfined`.
- Docker Engine from Docker's apt repository (`docker-ce`, `containerd.io`). Distro `docker.io` and `runc` packages work, but they carry their own versions and backports, so check their trackers instead of the numbers below.
- `sudo` on the host and a Docker Hub account (for Docker Hardened Images).

## Step 1: find out what you're really running

Start with an inventory. Don't skip `runc --version`; I'll explain why after the block.

{% raw %}
{% highlight bash %}
docker version --format 'Client {{.Client.Version}} / Engine {{.Server.Version}}'
docker info --format '{{json .SecurityOptions}}'
docker info | grep -E 'runc version|containerd version'
runc --version
dpkg -S "$(command -v runc)"
containerd --version
uname -r
sudo aa-status | grep docker-default
{% endhighlight %}
{% endraw %}

On my fresh Ubuntu 24.04 VM, `SecurityOptions` came back as:

{% highlight bash %}
["name=apparmor,profile=default","name=seccomp,profile=builtin","name=cgroupns"]
{% endhighlight %}

Later on you'll see `name=userns` and `name=no-new-privileges` show up once the daemon config from Step 3 is in place, and `name=rootless` in rootless mode (where `apparmor` disappears, which matters for Copy Fail).

Now the gotcha. The [Engine 29 release notes](https://docs.docker.com/engine/release-notes/29/) list which runc each release bundles: 29.7.0 shipped runc 1.4.3, 29.8.0 shipped 1.5.1, and 29.10.0 shipped 1.5.3, which fixes CVE-2026-119101. The latest Engine at the time of writing is 29.10.1 (November 24). But on an apt-based install, the runc binary comes from the `containerd.io` package, which is built separately. As I write this, [docker/packaging#614](https://github.com/docker/packaging/issues/614) is open asking for `containerd.io` to be rebuilt with runc 1.6.0, which fixes another issue (CVE-2026-135844, unbounded reads of user/group files). So the Engine version tells you what Docker tested with, and `runc --version` tells you what you actually run.

Here's what that looked like in the lab, with `docker-ce 5:29.10.1` and `containerd.io 2.4.2` from Docker's repository:

{% highlight bash %}
$ runc --version
runc version 1.5.3
commit: v1.5.3-0-g46365c62
spec: 1.3.0
go: go1.27.4
libseccomp: 2.5.5

$ dpkg -S "$(command -v runc)"
containerd.io: /usr/bin/runc
{% endhighlight %}

runc 1.5.3 covers CVE-2026-119101, but not the runc 1.6.0 fix for CVE-2026-135844, even on the newest Engine. `dpkg -S` confirms which package to watch for the update.

<img src="/assets/images/postsImages/Docker_Hardening_01.webp" class="alignnone" alt="Inventory on the lab VM: Docker Engine 29.10.1, SecurityOptions, runc 1.5.3 owned by the containerd.io package, kernel 6.8 with AF_ALG as a module">

What to aim for:

| Component | Minimum |
|---|---|
| Docker Engine | 29.10.1 (29.4.3 at the very least, for the Copy Fail profiles) |
| runc | 1.3.7, 1.4.4, 1.5.3 or 1.6.0 depending on branch |
| Kernel | Patched for CVE-2026-31431 per your distro's tracker |

When Docker published its Copy Fail post in May, Debian and RHEL 9 had kernel patches and Ubuntu didn't yet. Check [Ubuntu's CVE page](https://ubuntu.com/security/CVE-2026-31431) for your kernel flavor today rather than trusting that snapshot.

## Step 2: patch, and close the AF_ALG door while you wait

{% highlight bash %}
sudo apt-get update
sudo apt-get install --only-upgrade docker-ce docker-ce-cli containerd.io
sudo apt-get install --only-upgrade linux-image-generic
sudo systemctl restart docker
{% endhighlight %}

Since 29.4.3 the AppArmor profile reloads on daemon restart, so you don't need a reboot for the profile. You do need one for the kernel.

If the kernel patch isn't available for your flavor yet, Docker's interim suggestion is to stop the modules from loading. This only works if AF_ALG is built as a module, so check first:

{% highlight bash %}
grep CONFIG_CRYPTO_USER_API /boot/config-$(uname -r)
echo -e "blacklist af_alg\nblacklist algif_aead" | sudo tee /etc/modprobe.d/disable-af-alg.conf
lsmod | grep -E 'af_alg|algif'
{% endhighlight %}

If the config shows `=y`, the code is built into the kernel and the blacklist does nothing. If the modules are already loaded, they stay loaded until a reboot. Also check that nothing on the host actually uses the kernel crypto API from userspace before you blacklist it.

## Step 3: harden the daemon

Here's the baseline `/etc/docker/daemon.json` I'd use on a rootful host:

{% highlight json %}
{
  "userns-remap": "default",
  "no-new-privileges": true,
  "icc": false,
  "live-restore": true,
  "userland-proxy": false,
  "log-driver": "json-file",
  "log-opts": { "max-size": "10m", "max-file": "3" }
}
{% endhighlight %}

What each line is for:

- `userns-remap: default` makes Docker create a `dockremap` user and map container root to an unprivileged UID range on the host. This is the control the CVE-2025-31133 advisory credits with blocking most of the serious impact.
- `no-new-privileges` sets the flag for every container by default, so setuid binaries inside can't raise privileges.
- `icc: false` stops containers on the default bridge from talking to each other unless you link or network them on purpose.
- `userland-proxy: false` uses iptables for published ports instead of a `docker-proxy` process per port.
- `live-restore` keeps containers running across daemon restarts, which makes patching Docker less painful and therefore more likely to happen.

[userns-remap](https://docs.docker.com/engine/security/userns-remap/) has real costs, and they're the reason many people turn it off again:

- It's incompatible with `--pid=host`, `--network=host` and `--privileged`. Those containers need `--userns=host`, which is a decision you should make container by container. The daemon is clear about it: `cannot share the host's network namespace when user namespaces are enabled`, and for privileged, `privileged mode is incompatible with user namespaces`. Adding `--userns=host` made both run.
- Turning it on hides existing images and containers, because Docker uses a new data directory per remapped range. My image count went from 2 to 0 after the restart. Do it on a fresh host or plan to re-pull.
- Bind-mounted host directories need their ownership set for the remapped UIDs.
- `mknod` is blocked (`mknod: /tmp/n: Operation not permitted`).

After `sudo systemctl restart docker`, check which range `dockremap` got and the data directory named after it. Tutorials (including Docker's docs) show `231072`, but the number is whatever free range `/etc/subuid` had. On my VM it was `100000`:

{% highlight bash %}
$ grep dockremap /etc/subuid
dockremap:100000:65536

$ sudo ls -ld /var/lib/docker/100000.100000/
drwx--x--- 12 root 100000 4096 Dec  4 07:22 /var/lib/docker/100000.100000/
{% endhighlight %}

The more convincing check is to start a container and look at it from the host. With remapping on, `ps` shows the container's "root" process running as UID 100000, not 0.

<img src="/assets/images/postsImages/Docker_Hardening_04.webp" class="alignnone" alt="userns-remap on: SecurityOptions with userns, dockremap range 100000, uid_map 0 100000 65536, container root as UID 100000 on the host, and the daemon refusing host network and privileged mode">

On SELinux hosts (RHEL, Fedora), add `"selinux-enabled": true`. Without it you don't get the SELinux half of the Copy Fail mitigation. If you ship a custom profile with `"seccomp-profile": "/etc/docker/seccomp-strict.json"`, start from the current moby default, because an older copy won't have the AF_ALG rule.

The line that should never be in this file is `"hosts": ["tcp://0.0.0.0:2375"]`. Anyone who can reach that port is root on the host, and CVE-2026-34040 shows why an AuthZ plugin isn't a substitute for not exposing it. If you need remote access, use an SSH context:

{% highlight bash %}
docker context create remote-prod --docker "host=ssh://deploy@prod-01"
docker --context remote-prod ps
{% endhighlight %}

The same goes for the local socket. Membership in the `docker` group is root on the host by another name.

### Or skip all that and go rootless

If the host runs your own services and CI jobs, and doesn't need `--privileged` or host networking, [rootless mode](https://docs.docker.com/engine/security/rootless/) is the stronger answer to the runc class of bugs. The daemon and every container run as a normal user, so "root in the container escaped to the host" lands on that user instead.

{% highlight bash %}
sudo apt-get install -y uidmap docker-ce-rootless-extras
sudo systemctl disable --now docker.service docker.socket
sudo rm /var/run/docker.sock
dockerd-rootless-setuptool.sh install
export DOCKER_HOST=unix:///run/user/$(id -u)/docker.sock
sudo loginctl enable-linger $USER
docker info
{% endhighlight %}

Since Engine 29.5.0, rootless networking defaults to gvisor-tap-vsock and the packages no longer ship slirp4netns, so older tutorials about tuning slirp4netns are out of date. In the lab, `slirp4netns` wasn't installed and `rootlesskit` was running with `--net=gvisor-tap-vsock`.

What changes, seen from inside and outside:

{% raw %}
{% highlight bash %}
$ docker run --rm busybox cat /proc/self/uid_map
         0        501          1
         1     524288 1073741824

$ ps -o user,uid,cmd -C sleep      # a "root" container process, seen from the host
victor     501 sleep 60

$ docker info --format '{{json .SecurityOptions}}'
["name=seccomp,profile=builtin","name=rootless","name=cgroupns"]
{% endhighlight %}
{% endraw %}

Container root is my own user on the host. Notice what's missing from the last line, though: no `apparmor`. `cat /proc/self/attr/current` inside a rootless container returned `rootlesskit (unconfined)`, so the `deny network alg,` rule from the Copy Fail fix never applies here. My take: rootless is still the right default for build runners, and userns-remap is the compromise for hosts where something needs host networking. On rootless hosts, though, the kernel patch for Copy Fail isn't optional, and `seccomp=unconfined` there leaves nothing in front of AF_ALG.

<img src="/assets/images/postsImages/Docker_Hardening_05.webp" class="alignnone" alt="Rootless Docker: no apparmor in SecurityOptions, container root mapped to the user, rootlesskit unconfined, and AF_ALG opening once seccomp is off">

## Step 4: harden the workload

Daemon settings set the floor. Each container should still ask for less:

{% highlight bash %}
docker run -d --name api \
  --user 10001:10001 \
  --read-only --tmpfs /tmp:rw,noexec,nosuid,size=64m \
  --cap-drop ALL \
  --security-opt no-new-privileges:true \
  --pids-limit 256 --memory 256m --cpus 1 \
  -p 127.0.0.1:8080:8080 \
  dhi.io/python:3.13 python -m http.server 8080
{% endhighlight %}

No `--cap-add NET_BIND_SERVICE`, because port 8080 doesn't need it. No seccomp flag either; the default profile is the one that carries the AF_ALG rule, and leaving it alone is the point. Publishing on `127.0.0.1` keeps the port off the network until a reverse proxy decides otherwise.

The Compose version:

{% highlight yaml %}
services:
  api:
    image: dhi.io/python:3.13
    command: ["python", "-m", "http.server", "8080"]
    user: "10001:10001"
    read_only: true
    tmpfs:
      - /tmp:rw,noexec,nosuid,size=64m
    cap_drop: [ALL]
    security_opt:
      - no-new-privileges:true
    pids_limit: 256
    mem_limit: 256m
    cpus: 1.0
    ports:
      - "127.0.0.1:8080:8080"
{% endhighlight %}

Check the image's default user with `docker inspect` before forcing `user:`. Hardened images usually set one already, and overriding it can break file permissions inside the image.

## Step 5: start from a smaller image

Docker Hardened Images became [free under Apache 2.0](https://www.docker.com/press-release/docker-makes-hardened-images-free-open-and-transparent-for-everyone/) on December 17, 2025. There are more than 1,000 of them, built on Debian or Alpine, each with an SBOM and SLSA Build Level 3 provenance. The paid tier adds a remediation SLA, FIPS and STIG variants, and extended support after upstream end of life. For most of us the free tier is the interesting part.

You need to log in even for the free images:

{% highlight bash %}
docker login dhi.io
docker pull dhi.io/python:3.13
{% endhighlight %}

Runtime tags generally ship without a shell or package manager and run as non-root. In the lab, `dhi.io/python:3.13` ran as UID `65532` by default, and asking it for a shell failed at `runc create` with `exec: "sh": executable file not found in $PATH`. The post's `docker run` example from Step 4, with `--user 10001:10001` and the rest of the flags, ran fine against it. The `-dev` variant is a different story: `docker inspect` showed `User=0`, so it runs as root. Keep `-dev` in the build stage, where it belongs. The `-dev` tags include a shell, compilers and a package manager, which is why the [docs](https://docs.docker.com/dhi/) pair them in a multi-stage build:

{% highlight dockerfile %}
FROM dhi.io/golang:1.22-dev AS build
WORKDIR /app
COPY . .
RUN CGO_ENABLED=0 go build -o myapp

FROM dhi.io/static:20230311
COPY --from=build /app/myapp /myapp
ENTRYPOINT ["/myapp"]
{% endhighlight %}

That's the docs example as written; check the current tags before you copy the version numbers. Docker claims up to 95% fewer vulnerabilities than community images. I wouldn't repeat that number to anyone without measuring it on your own stack:

{% highlight bash %}
trivy image --severity HIGH,CRITICAL python:3.13
trivy image --severity HIGH,CRITICAL python:3.13-slim
trivy image --severity HIGH,CRITICAL dhi.io/python:3.13
{% endhighlight %}

Here's what Trivy 0.77.0 reported on December 4, 2026 (arm64 images):

| Image | Size | HIGH + CRITICAL | CRITICAL |
|---|---|---|---|
| `python:3.13` | 1.13 GB | 414 | 6 |
| `python:3.13-slim` | 144 MB | 59 | 0 |
| `dhi.io/python:3.13` | 84.7 MB | 22 | 0 |

Against the full image it's a 95% drop, which matches Docker's marketing almost exactly. Against `-slim`, which is what most teams that care already use, it's about 63%. That's still a real improvement, and it's the honest comparison. These numbers will be different next week, so run the comparison against the tags you use.

<img src="/assets/images/postsImages/Docker_Hardening_06.webp" class="alignnone" alt="Docker Hardened Images: runtime image runs as UID 65532 with no shell, dev image as root, and Trivy HIGH and CRITICAL counts for python:3.13, python:3.13-slim and dhi.io/python:3.13">

If you followed the [SBOM post with Trivy and Syft](/sbom-trivy-syft/), the attestations are where this gets more useful than a CVE count. `oras discover dhi.io/node:24-dev --platform linux/amd64` lists them (the `--platform` flag is required). For your own images, [Cosign](/signing-container-images-cosign-sigstore/) is now the way to go, because Engine 29.0.0 removed Docker Content Trust from the CLI.

Be clear about what a hardened base image buys you, though. It shrinks what an attacker finds after getting into the container. It doesn't change anything in the matrix above, because none of those bugs needed a vulnerable package in the image.

## Step 6: verify from the inside

Configuration files show what you asked for. The container's view of itself shows what you got.

### The AF_ALG test

This doesn't exploit anything. It only tries to open the socket type Copy Fail needs:

{% highlight bash %}
docker run --rm python:3.13-slim python3 -c \
  "import socket; s=socket.socket(socket.AF_ALG, socket.SOCK_SEQPACKET, 0); print('AF_ALG OPEN - exposed')"
{% endhighlight %}

In a throwaway VM, run it with each combination of profiles. This is what Engine 29.10.1 on Ubuntu 24.04 gave me (the first line runs the same Python as an unprivileged user directly on the host, outside Docker):

| Where | Result |
|---|---|
| Host, user `nobody` | `AF_ALG OPEN - exposed` |
| Container, default profiles | `PermissionError: [Errno 1] Operation not permitted` |
| `--security-opt seccomp=unconfined` (AppArmor only) | `PermissionError: [Errno 13] Permission denied` |
| `--security-opt apparmor=unconfined` (seccomp only) | `PermissionError: [Errno 1] Operation not permitted` |
| Both unconfined | `AF_ALG OPEN - exposed` |
| `--cap-drop ALL --read-only` | `PermissionError: [Errno 1] Operation not permitted` |
| userns-remap, both unconfined | `AF_ALG OPEN` |
| Rootless, `seccomp=unconfined` | `AF_ALG OPEN` |

The error number tells you which layer stopped it: `Errno 1` (EPERM) is seccomp, `Errno 13` (EACCES) is AppArmor. That's the layering from the Copy Fail section, visible in one command. The `--cap-drop ALL --read-only` row is blocked by seccomp, not by those flags. The host line just shows that this kernel allows AF_ALG, which is normal. It says nothing about whether it's patched for Copy Fail, so check that against your distro's tracker.

<img src="/assets/images/postsImages/Docker_Hardening_02.webp" class="alignnone" alt="AF_ALG socket test: open on the host, blocked by seccomp with Errno 1, by AppArmor with Errno 13, and open only with both profiles disabled">

If your default container prints `AF_ALG OPEN - exposed`, your Engine is older than 29.4.3 or something replaced the default seccomp profile.

### What the process sees

Use a small image with a shell and the same flags as your workload:

{% highlight bash %}
docker run --rm -it --read-only --cap-drop ALL \
  --security-opt no-new-privileges:true busybox sh
{% endhighlight %}

Inside:

{% highlight bash %}
grep -E 'NoNewPrivs|Seccomp|CapEff|CapBnd' /proc/self/status
cat /proc/self/attr/current
cat /proc/self/uid_map
touch /should-fail
{% endhighlight %}

Here's the default `busybox` next to the hardened one, from the lab:

| Check | Default container | Hardened container | What it tells you |
|---|---|---|---|
| `NoNewPrivs` | `0` | `1` | setuid binaries can't escalate |
| `Seccomp` | `2` | `2` | a seccomp filter is active |
| `CapEff` | `00000000a80425fb` | `0000000000000000` | effective capabilities |
| `attr/current` | `docker-default (enforce)` | `docker-default (enforce)` | AppArmor profile applied |
| `uid_map` | `0 0 4294967295` | `0 0 4294967295` (`0 100000 65536` once userns-remap is on) | whether container root is host root |
| `touch /should-fail` | succeeds | `Read-only file system` | rootfs is read-only |

`capsh --decode=00000000a80425fb` on the host lists the 14 capabilities Docker grants by default, including `cap_net_raw`, `cap_mknod` and `cap_setuid`. Once userns-remap was on, `NoNewPrivs` was `1` even without the flag, because `daemon.json` sets it for every container.

<img src="/assets/images/postsImages/Docker_Hardening_03.webp" class="alignnone" alt="Default busybox container next to the hardened one: capabilities, NoNewPrivs, seccomp, AppArmor, uid_map and read-only rootfs">

The `uid_map` line is the one I'd check first. `0 0 4294967295` means UID 0 in the container is UID 0 on the host, and every runc bug in this post is worse because of it.

### What the host exposes

{% highlight bash %}
ss -ltnp | grep -E ':2375|:2376'
{% endhighlight %}

{% raw %}
{% highlight bash %}
docker ps -q | xargs docker inspect \
  --format '{{.Name}} {{range .Mounts}}{{.Source}} {{end}}' | grep docker.sock
{% endhighlight %}
{% endraw %}

The first should return nothing for 2375; 2376 is acceptable only with TLS client verification. The second should return nothing at all. To make sure the one-liner actually catches something, I started a throwaway container with the socket mounted, and it printed `/sockuser /var/run/docker.sock`. Every container with `docker.sock` mounted (Traefik, Portainer, a CI agent) is a container that can start a privileged container on your host whenever it wants. If you really need one, put a socket proxy that allows only the API calls it uses in front of it.

### Docker Bench, with a caveat

[Docker Bench for Security](https://github.com/docker/docker-bench-security) still runs and still catches the basics. Its latest release maps to CIS Docker Benchmark 1.6.0, though, while CIS published v1.9.0 for Docker 29 in November 2026. The README says the Docker Hub image is outdated, so run it from source:

{% highlight bash %}
git clone https://github.com/docker/docker-bench-security.git
cd docker-bench-security
sudo sh docker-bench-security.sh
{% endhighlight %}

On the lab host, with userns-remap and the `daemon.json` above, it ran 86 checks and reported 35 PASS and 22 WARN, plus INFO and NOTE lines. The output still says `Based on the CIS Docker Benchmark 1.6.0`. Treat it as a baseline. It knows nothing about Copy Fail or the 2026 runc fixes, and it never ran the AF_ALG test that showed the rootless gap.

## If you're on Docker Desktop

Desktop is a different product with its own bugs. [CVE-2025-9074](https://docs.docker.com/security/security-announcements/) let containers reach the Engine API without a socket mount, and Enhanced Container Isolation didn't mitigate it (fixed in 4.44.3). This year added Model Runner container-to-host RCEs (CVE-2026-5817 fixed in 4.68.0, CVE-2026-5843 in 4.71.0) and a virtio-fs symlink escape in Docker Sandboxes (CVE-2026-77179, fixed in 0.42.0). If you run AI agents in Sandboxes, keep it updated as aggressively as the agent itself. More broadly, Desktop is a developer tool. Don't make it the thing standing between untrusted code and your laptop unless you've read its advisories, and keep servers on Engine. The [Shirudo post](/shirudo-ebpf-shields-ai-agent/) covers a different take on putting a boundary around agent workloads.

## What I'd actually prioritize

If you only have an afternoon:

1. **Run `runc --version` and `uname -r` on every Docker host.** Then patch both. Nothing else on this list matters if runc is 1.3.2 and the kernel predates Copy Fail.
2. **Move CI build runners to rootless Docker,** or at least give them their own short-lived VMs. The runc trio was reachable through `docker buildx build`, and build hosts are where untrusted Dockerfiles run.
3. **Turn on userns-remap on the remaining rootful hosts,** starting with new ones.
4. **Grep for `docker.sock` mounts and port 2375.** Fix those that day.
5. **Leave the default seccomp and AppArmor profiles on.** Every `seccomp=unconfined` in your Compose files needs an owner and a reason.
6. Add per-container flags and hardened base images after that. They're worth it, they just aren't what stopped this year's escapes.

For ongoing coverage, scan images in the pipeline ([Trivy in GitHub Actions](/trivy-github-actions-container-iac-scanning/) works for this) and watch the [runc advisories page](https://github.com/opencontainers/runc/security/advisories) and the Engine release notes.

## Wrapping up

The 2025 runc trio and Copy Fail showed the same thing from two sides: containers on a host share runc's setup path and one kernel. Patching runc and the kernel fixes the bugs we know about. User namespaces or rootless mode limit what the next runc bug can reach. The default seccomp and AppArmor profiles only cover kernel interfaces that someone has already blocked. Per-container flags and slim images reduce what an attacker can do inside, but none of the escapes in this post needed any of that. The one thing I'd add to every Docker host checklist after running this lab is the AF_ALG test from Step 6, run once with `seccomp=unconfined`. On a rootful Ubuntu host it fails with `Errno 13`. On a rootless one it opens, and that's when you know the kernel patch has to come first.

Happy scripting!
