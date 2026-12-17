---
title: 'OpenBao on OCI Always Free: KMS Auto-Unseal and Private TLS'
author: Victor Silva
date: 2026-12-16T21:04:42+00:00
layout: post
permalink: /openbao-oci-free-tier/
excerpt: "Run OpenBao 2.7 on an OCI Always Free A1 VM with OCI KMS auto-unseal, a private CA from OCI Certificates and Raft snapshots to Object Storage."
categories:
  - OCI
  - Security
  - Terraform
tags:
  - openbao
  - oci-vault
  - oci-kms
  - auto-unseal
  - oci-certificates
  - always-free
  - instance-principal
  - secrets-management
---

I wanted to see OpenBao on OCI fail the way it's supposed to. The node auto-unseals with an OCI KMS key, so if I removed the `use keys` statement from the VM's policy and restarted the service, I expected OpenBao to come back sealed and wait for me. It didn't. OpenBao 2.7 refused to start at all, systemd retried three times in fifteen seconds, printed `Start request repeated too quickly`, and stopped trying. When I restored the policy a couple of minutes later nothing happened, because nothing was running anymore.

That's the kind of detail you only find by running it. So this post is a full OpenBao deployment on OCI, built only from Always Free resources, and everything below comes from a lab I ran in my tenancy today and then tore down. It covers a private A1 VM with no public IP, auto-unseal through the OCI KMS plugin, TLS from a private CA in OCI Certificates, daily Raft snapshots to Object Storage, and a restore onto a brand-new VM to simulate Oracle reclaiming an idle free instance. Along the way I hit a Terraform provider bug in OCI Certificates, a certificate that came out valid until 2037 without me asking, and an audit trail that leaves out the operations you'd most like to see.

## Why OpenBao when OCI Vault is already free

OCI Vault is good and it's cheap. Software-protected keys are free, you get 20 HSM key versions and 150 secrets on Always Free, and I've written about using it for [Terraform pipeline secrets](/oci-vault-secrets-management-terraform/). If all you need is to store a database password and read it with an instance principal, use OCI Vault and stop reading.

OpenBao, the Linux Foundation fork of HashiCorp Vault from before the BSL change, covers things OCI Vault doesn't try to do:

- **Dynamic secrets.** Database credentials created per request with a lease, revoked when the lease ends.
- **A PKI engine** that issues short-lived certificates to workloads through an API, with roles and policies.
- **Transit** as an encryption service with its own policies, key rotation and rewrap, independent of where the app runs.
- **One policy language across clouds.** If you have workloads in OCI, Azure and on-premises, a single OpenBao gives them all the same paths and the same audit log.

There's one gap to know about up front. HashiCorp Vault has an OCI auth method (`auth/oci`) that lets an instance log in with its instance principal. **OpenBao doesn't have one.** The auth plugins in the [openbao-plugins](https://github.com/openbao/openbao-plugins) repo cover AWS, Azure, GCP, GitHub, Kerberos, LDAP and RADIUS, and that's it. So the server side of this setup is fully OCI-native, but your apps on OCI will authenticate with AppRole, JWT or TLS certificates. I come back to that near the end.

## What it costs: nothing, if you stay in the home region

Always Free only applies in your tenancy's home region (mine is `sa-saopaulo-1`). Here's what the lab uses against each allowance:

| Resource | Lab usage | Always Free allowance |
|---|---|---|
| `VM.Standard.A1.Flex` | 1 OCPU / 6 GB | 1,500 OCPU-h + 9,000 GB-h per month (~2 OCPU / 12 GB) |
| Boot volume | 50 GB | 200 GB total block storage |
| VCN, NAT gateway, service gateway | 1 each | no charge |
| Bastion | 1 STANDARD | free |
| Vault (DEFAULT type) + AES key | 1 software key | software keys are free |
| RSA key for the CA | 1 HSM key version | 20 HSM key versions |
| OCI Certificates | 1 CA, 1 certificate | 5 CAs, 150 certificates |
| Object Storage | ~22 KB per snapshot | 20 GB |

The A1 allowance was halved on 15 June 2026 (I covered that in the [Always Free security guide](/oci-always-free-tier-security-guide/)). I ran this on a PAYG tenancy, but kept the VM at 1 OCPU / 6 GB so it fits a pure free account with room to spare.

Two things are **not** free and are easy to pick by accident: a virtual private vault (`VIRTUAL_PRIVATE` type), and any Bastion alternative that needs a public load balancer. The design below avoids both.

## Architecture

{% highlight text %}
 your laptop ──SSH──▶ OCI Bastion (port forwarding session)
                              │
              ┌───────────────▼─────────── private subnet 10.40.1.0/24 ──┐
              │  openbao (A1, 10.40.1.10, no public IP)                  │
              │   ├─ bao server, Raft storage                            │
              │   ├─ kms-oci plugin ──────────▶ OCI KMS (seal key)       │
              │   ├─ openbao-fetch-cert ──────▶ OCI Certificates         │
              │   └─ openbao-snapshot ────────▶ Object Storage bucket    │
              └───────┬──────────────────────────────┬───────────────────┘
                      │ service gateway              │ NAT gateway
                      ▼ (OCI APIs)                   ▼ (dnf, github.com, ghcr.io)
{% endhighlight %}

The VM uses its instance principal for everything. The seal key, the TLS private key, and the snapshot bucket all use it, and there's no API key or config file with credentials on the box. Each permission is scoped to a single OCID.

## What changed in OpenBao 2.7 that matters here

If you've followed older guides for Vault or OpenBao on OCI, four things are different in 2.7 (current release is 2.7.3, from 19 November 2026):

1. **`ocikms` is no longer built in.** Since 2.7.0, cloud KMS seals ship as external plugins. The OCI one is [`openbao-plugin-kms-oci`](https://github.com/openbao/openbao-plugins), v0.1.1 at the time of writing. KMS plugins can't be registered through the API (the server needs them while it's still sealed), so you declare them in the config file with a `plugin "kms"` block.
2. **The `file` storage backend is gone.** Use `raft` for a single node too.
3. **`tls_auto_reload`** on the listener picks up a renewed certificate without a SIGHUP.
4. **`disable_mlock` is obsolete.** mlock support was removed back in OpenBao 2.0, and 2.7 logs `unknown or unsupported field disable_mlock` if you still set it. Plenty of copy-pasted configs still have it.

## Prerequisites

- OCI CLI 3.x and Terraform 1.6+ on your machine, with an API key profile for a user who can create compartments, dynamic groups and policies in the tenancy.
- Your tenancy's home region and tenancy OCID.
- The lab code: everything below is in [`labs/openbao-oci-free-tier`](https://github.com/vmsilvamolina/vmsilvamolina.github.io/tree/main/labs/openbao-oci-free-tier) with numbered scripts. I'll show the parts that matter.

## Step 1: a private network with a free way in

The VM gets no public IP. You get in through OCI Bastion, which is free, and specifically through a **port forwarding** session, which doesn't need the Bastion plugin of Oracle Cloud Agent to be running on the target ([I compared both session types here](/oci-bastion-service-terraform/)).

The subnet has two routes. OCI API calls (KMS, Certificates, Object Storage) go through the service gateway and stay on Oracle's network. Package and plugin downloads go out through the NAT gateway:

{% highlight hcl %}
resource "oci_core_route_table" "private" {
  compartment_id = oci_identity_compartment.lab.id
  vcn_id         = oci_core_vcn.lab.id
  display_name   = "${local.name}-private-rt"

  # OCI APIs (KMS, Certificates, Object Storage) stay on the Oracle network
  route_rules {
    destination       = data.oci_core_services.all.services[0].cidr_block
    destination_type  = "SERVICE_CIDR_BLOCK"
    network_entity_id = oci_core_service_gateway.sgw.id
  }

  # Package and plugin downloads (yum.oracle.com, github.com, ghcr.io)
  route_rules {
    destination       = "0.0.0.0/0"
    destination_type  = "CIDR_BLOCK"
    network_entity_id = oci_core_nat_gateway.nat.id
  }
}

resource "oci_bastion_bastion" "lab" {
  compartment_id               = oci_identity_compartment.lab.id
  name                         = "openbaolab"
  bastion_type                 = "STANDARD"
  target_subnet_id             = oci_core_subnet.private.id
  client_cidr_block_allow_list = [var.operator_cidr] # your public IP /32
  max_session_ttl_in_seconds   = 10800
}
{% endhighlight %}

The security list only allows 22 and 8200 from inside the subnet, because Bastion sessions originate from an address in the target subnet. On the instance I also set `are_legacy_imds_endpoints_disabled = true`, so only IMDSv2 answers. The instance principal certificates live behind that endpoint, so IMDSv1 isn't worth leaving open.

Opening the tunnel takes two commands:

{% highlight bash %}
SID=$(oci bastion session create-port-forwarding \
  --bastion-id "$BASTION_ID" \
  --ssh-public-key-file keys/id_ed25519.pub \
  --target-private-ip 10.40.1.10 --target-port 22 \
  --session-ttl 10800 \
  --wait-for-state SUCCEEDED --wait-for-state FAILED \
  --query 'data.resources[0].identifier' --raw-output)

ssh -i keys/id_ed25519 -o IdentitiesOnly=yes -f -N \
  -L 2222:10.40.1.10:22 -p 22 "$SID@host.bastion.sa-saopaulo-1.oci.oraclecloud.com"
{% endhighlight %}

One quirk: the session reported `ACTIVE` and my first SSH attempt still got `Permission denied (publickey)`. A few seconds later the same command worked. The lab script retries for that reason.

## Step 2: keys and the IAM that holds it together

A single DEFAULT vault holds two keys with different jobs:

{% highlight hcl %}
resource "oci_kms_vault" "lab" {
  compartment_id = oci_identity_compartment.lab.id
  display_name   = "${local.name}-vault"
  vault_type     = "DEFAULT" # virtual private vaults are not Always Free
}

# Seal key: software-protected keys are free without limit
resource "oci_kms_key" "seal" {
  compartment_id      = oci_identity_compartment.lab.id
  display_name        = "${local.name}-seal"
  management_endpoint = oci_kms_vault.lab.management_endpoint
  protection_mode     = "SOFTWARE"
  key_shape {
    algorithm = "AES"
    length    = 32
  }
}

# CA key: OCI Certificates only accepts HSM keys (1 of the 20 free HSM key versions)
resource "oci_kms_key" "ca" {
  compartment_id      = oci_identity_compartment.lab.id
  display_name        = "${local.name}-ca"
  management_endpoint = oci_kms_vault.lab.management_endpoint
  protection_mode     = "HSM"
  key_shape {
    algorithm = "RSA"
    length    = 256 # bytes, so RSA 2048
  }
}
{% endhighlight %}

A software key for the seal is a deliberate choice. The seal key wraps OpenBao's root key, so protecting it in an HSM is nicer. But software keys are unlimited on Always Free and HSM key versions are counted, and every rotation of the seal key would use up another one. For a lab or a small team the software key is fine. If you have compliance requirements, switch `protection_mode` to `HSM` and budget the versions.

Two dynamic groups follow: one matching instances in the compartment, and one matching certificate authorities (OCI Certificates needs its own permission to sign with the HSM key). The VM's policy is where most of the security lives:

{% highlight hcl %}
resource "oci_identity_policy" "servers" {
  compartment_id = oci_identity_compartment.lab.id
  name           = "${local.name}-servers"
  statements = [
    # Auto-unseal: encrypt/decrypt with the seal key only
    "allow dynamic-group ${oci_identity_dynamic_group.servers.name} to use keys in compartment id ${oci_identity_compartment.lab.id} where target.key.id = '${oci_kms_key.seal.id}'",
    # TLS: download its own certificate with the private key, nothing else
    "allow dynamic-group ${oci_identity_dynamic_group.servers.name} to read leaf-certificate-bundles in compartment id ${oci_identity_compartment.lab.id} where all {target.leaf-certificate.id = '${oci_certificates_management_certificate.server.id}', target.leaf-certificate.bundle-type = 'CERTIFICATE_CONTENT_WITH_PRIVATE_KEY'}",
    # Snapshots: write and read, never delete
    "allow dynamic-group ${oci_identity_dynamic_group.servers.name} to read buckets in compartment id ${oci_identity_compartment.lab.id} where target.bucket.name = '${oci_objectstorage_bucket.snapshots.name}'",
    "allow dynamic-group ${oci_identity_dynamic_group.servers.name} to manage objects in compartment id ${oci_identity_compartment.lab.id} where all {target.bucket.name = '${oci_objectstorage_bucket.snapshots.name}', any {request.permission = 'OBJECT_CREATE', request.permission = 'OBJECT_INSPECT', request.permission = 'OBJECT_READ'}}",
  ]
}
{% endhighlight %}

The second statement matters more than it looks. `read leaf-certificate-bundles` without conditions lets the principal download the private key of **every** certificate in the compartment that OCI manages. Pinning `target.leaf-certificate.id` limits it to one certificate. The `bundle-type` condition makes it explicit in the policy that this principal is allowed private keys, which helps when someone reviews the policy later. (If you want more on how to write OCI policies, start with [OCI IAM with Terraform](/oci-iam-terraform/).)

The snapshot statements leave out `OBJECT_DELETE` on purpose. A compromised VM can write garbage snapshots but can't erase the good ones, and bucket versioning covers overwrites.

## Step 3: a private CA, and two surprises from OCI Certificates

The root CA is generated inside OCI and signs with the HSM key:

{% highlight hcl %}
resource "oci_certificates_management_certificate_authority" "root" {
  compartment_id = oci_identity_compartment.lab.id
  name           = "${local.name}-root-ca"
  kms_key_id     = oci_kms_key.ca.id

  certificate_authority_config {
    config_type       = "ROOT_CA_GENERATED_INTERNALLY"
    signing_algorithm = "SHA256_WITH_RSA"
    subject {
      common_name  = "OpenBao Lab Root CA"
      organization = "blog.victorsilva.com.uy lab"
    }
  }

  depends_on = [oci_identity_policy.ca] # the CA must be able to use its key
}
{% endhighlight %}

The server certificate is issued by that CA, with SANs for the VCN DNS name, the private IP, and `localhost`/`127.0.0.1` for local CLI calls. My first version had a `validity` block with `timeadd(plantimestamp(), "2160h")` for 90 days. `terraform apply` failed:

{% highlight text %}
Error: 400-InvalidParameter, Unable to process JSON input
  with oci_certificates_management_certificate.server
Provider version: 9.16.0, released on 2026-12-09.
{% endhighlight %}

I tested fields one at a time with the CLI and found the cause: the Certificates API rejects RFC 3339 timestamps without fractional seconds. `2027-03-15T13:05:19Z` fails and `2027-03-15T13:05:19.000Z` works. I tried formatting the date myself in Terraform, and with `TF_LOG=DEBUG` saw that provider 9.16.0 parses the value and re-serializes it without the fraction anyway, so there's nothing to fix from HCL.

So I removed the `validity` block, and that's where the second surprise came from. When I checked the certificate the VM was serving:

{% highlight text %}
subject=CN=openbao.priv.baolab.oraclevcn.com
issuer=CN=OpenBao Lab Root CA, O=blog.victorsilva.com.uy lab
notAfter=Dec 31 23:59:59 2037 GMT
{% endhighlight %}

**With no validity, the leaf inherits the CA's expiry date.** The CA defaults to 2037-12-31, so my "short-lived" TLS certificate was good for 11 years. The renewal rule (`P60D`) still issues new versions on schedule, but every old version and its private key stay valid until 2037. If one of those keys leaks, rotation doesn't help.

The workaround is a `terraform_data` resource that issues a 90-day version through the CLI right after the certificate is created:

{% highlight hcl %}
resource "terraform_data" "server_cert_validity" {
  triggers_replace = [oci_certificates_management_certificate.server.id]

  provisioner "local-exec" {
    command = <<-CMD
      oci certs-mgmt certificate update-certificate-managed-internally \
        --profile ${var.oci_profile} \
        --certificate-id ${oci_certificates_management_certificate.server.id} \
        --stage CURRENT --force --wait-for-state ACTIVE \
        --validity '{"timeOfValidityNotAfter":"${formatdate("YYYY-MM-DD'T'hh:mm:ss'.000Z'", timeadd(plantimestamp(), "2160h"))}"}' \
        --query 'data."lifecycle-state"' --raw-output
    CMD
  }
}
{% endhighlight %}

After applying it, the current version showed `notAfter` 2027-03-15. It's not elegant. I'd rather fix it in the provider than live with a local-exec, but I'd also rather have the local-exec than an 11-year key. If you use OCI Certificates for anything, check `notAfter` on your leaves today.

## Step 4: install OpenBao and fetch TLS with the instance principal

On the VM (Oracle Linux 9.8, aarch64), the install script adds the OCI CLI from the `ol9_developer` repo and installs the OpenBao RPM only after checking it against the release's `checksums.txt`:

{% highlight bash %}
dnf -y install oraclelinux-developer-release-el9
dnf -y install python39-oci-cli jq

v=2.7.3
base="https://github.com/openbao/openbao/releases/download/v$v"
curl -sSLO "$base/openbao_${v}_linux_arm64.rpm"
curl -sSLO "$base/checksums.txt"
grep " openbao_${v}_linux_arm64.rpm$" checksums.txt | sha256sum -c -
dnf -y install "./openbao_${v}_linux_arm64.rpm"
{% endhighlight %}

The RPM creates the `openbao` user, `/etc/openbao/openbao.hcl`, `/opt/openbao` for data, and a hardened systemd unit. Its post-install script also generates a self-signed certificate in `/opt/openbao/tls`, which you'll ignore.

The real certificate comes from OCI Certificates. This is the `openbao-fetch-cert` script, which runs once at install and then daily from a systemd timer:

{% highlight bash %}
#!/usr/bin/env bash
set -euo pipefail
CERT_ID="$(cat /etc/openbao/tls/certificate-id)"
DIR=/etc/openbao/tls
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

oci certificates certificate-bundle get --auth instance_principal \
  --certificate-id "$CERT_ID" \
  --bundle-type CERTIFICATE_CONTENT_WITH_PRIVATE_KEY > "$TMP/bundle.json"

python3 - "$TMP" <<'PY'
import json, sys, os
d = json.load(open(os.path.join(sys.argv[1], "bundle.json")))["data"]
open(os.path.join(sys.argv[1], "server.crt"), "w").write(d["certificate-pem"].strip() + "\n" + d["cert-chain-pem"].strip() + "\n")
open(os.path.join(sys.argv[1], "server.key"), "w").write(d["private-key-pem"])
open(os.path.join(sys.argv[1], "ca.crt"), "w").write(d["cert-chain-pem"])
print("version", d["version-number"], "serial", d["serial-number"])
PY

install -o root -g openbao -m 0640 "$TMP/server.key" "$DIR/server.key.new"
install -o root -g openbao -m 0644 "$TMP/server.crt" "$DIR/server.crt.new"
install -o root -g root    -m 0644 "$TMP/ca.crt"     "$DIR/ca.crt"
mv -f "$DIR/server.key.new" "$DIR/server.key"
mv -f "$DIR/server.crt.new" "$DIR/server.crt"
{% endhighlight %}

The `mv` at the end matters. `tls_auto_reload` polls the files, and an atomic rename means it never sees a half-written key. The key is `0640 root:openbao`, so the service can read it and `opc` can't. One mistake of mine to avoid: I first created `/etc/openbao/tls` as `0750`, so `opc` couldn't read `ca.crt` either, and `bao status` failed with `Error loading CA File: ... permission denied`. The directory needs `0755`. The key file's mode is what protects the key.

## Step 5: the config, and watching the plugin arrive

{% highlight hcl %}
ui           = true
api_addr     = "https://10.40.1.10:8200"
cluster_addr = "https://10.40.1.10:8201"

# KMS plugins can't be registered through the API (they must work while sealed),
# so they are declared here. OpenBao pulls the image and checks the digest.
plugin_directory     = "/opt/openbao/plugins"
plugin_auto_download = true

plugin "kms" "ocikms" {
  image = "ghcr.io/openbao/openbao-plugin-kms-oci:v0.1.1@sha256:dd666ab68d9ce404e0405a7c4456adb96599c7e53aeb653a089eff6fc535ce67"
}

# No auth_type_api_key: the plugin uses the instance principal
seal "ocikms" {
  key_id              = "ocid1.key.oc1.sa-saopaulo-1...."
  crypto_endpoint     = "https://<vault>-crypto.kms.sa-saopaulo-1.oraclecloud.com"
  management_endpoint = "https://<vault>-management.kms.sa-saopaulo-1.oraclecloud.com"
}

storage "raft" {
  path    = "/opt/openbao/data"
  node_id = "openbao-1"
}

listener "tcp" {
  address         = "0.0.0.0:8200"
  cluster_address = "10.40.1.10:8201"
  tls_cert_file   = "/etc/openbao/tls/server.crt"
  tls_key_file    = "/etc/openbao/tls/server.key"
  tls_min_version = "tls13"
  tls_auto_reload = true
}
{% endhighlight %}

Pin the plugin by digest. The tag `v0.1.1` is mutable, and the digest isn't. The image index is multi-arch, so the same reference works on A1 and on x86. If you'd rather not pull from ghcr.io at boot, download the release binary, verify it, put it in `plugin_directory`, and use `command = "..."` instead of `image`.

On first start, the journal shows the download and the seal configuration:

{% highlight text %}
[INFO]  plugins: downloading plugin from OCI registry: plugin=kms-ocikms reference=ghcr.io/openbao/openbao-plugin-kms-oci:v0.1.1@sha256:dd666ab6...
[INFO]  plugins: found plugin binary in OCI image: plugin=kms-ocikms entry=openbao-plugin-kms-oci size=14614688
[INFO]  plugins: downloaded plugin: plugin=kms-ocikms symlink_path=/opt/openbao/plugins/kms-ocikms-v0.1.1
        Auto Seal: ocikms (builtin: false, crypto_endpoint: "https://...-crypto.kms.sa-saopaulo-1.oraclecloud.com", ..., principal_type: "instance")
[WARN]  failed to unseal core: error="stored unseal keys are supported, but none were found: is the server initialized?"
{% endhighlight %}

The output shows `builtin: false` and `principal_type: "instance"`, which confirms both the plugin and the authentication mode. The warning just means the server hasn't been initialized yet.

## Step 6: initialize

{% highlight bash %}
export BAO_ADDR=https://127.0.0.1:8200 BAO_CACERT=/etc/openbao/tls/ca.crt
bao operator init -format=json > init.json   # keep this OFF the VM
bao status
{% endhighlight %}

{% highlight text %}
Seal Type                ocikms
Recovery Seal Type       shamir
Initialized              true
Sealed                   false
Total Recovery Shares    5
Threshold                3
Version                  2.7.3
Storage Type             raft
HA Mode                  active
{% endhighlight %}

`init` returned 5 recovery keys and **zero** unseal keys, and the node unsealed itself immediately. Recovery keys don't unseal anything. You need them for operations such as generating a new root token or migrating the seal. Treat them like the root token: split them between people and store them outside OCI. Anyone who controls the KMS key and the Raft data can start this cluster, so the recovery keys are your path back if the key or tenancy access is lost.

## Testing it

I ran five checks. They're in the numbered scripts, and the output below is what I got.

### Restart and the KMS negative test

A plain `systemctl restart openbao` came back with `sealed: false`, with nobody involved. Then I removed the `use keys` statement from the VM's policy, waited 120 seconds for IAM to propagate, and restarted:

{% highlight text %}
Error configuring seal "ocikms": failed key_id validation: error encrypting data:
  Service error:NotAuthorizedOrNotFound. Key or Vault does not exist or you are not
  authorized to access them.. http status code: 404.
openbao.service: Scheduled restart job, restart counter is at 1.
...
openbao.service: Start request repeated too quickly.
{% endhighlight %}

The plugin test-encrypts with the key while the server starts. If that fails, the process exits, so the API never comes up sealed. It doesn't come up at all. The security outcome is what you want: no KMS, no secrets. The operational outcome is worse. The packaged unit has `StartLimitBurst=3` within `StartLimitIntervalSec=60` and `RestartSec=5`, so after about fifteen seconds of failures systemd gives up for good. Picture the VM rebooting during a short IAM or KMS problem: OpenBao stays down until someone logs in and restarts it.

I fixed it with a drop-in:

{% highlight ini %}
# /etc/systemd/system/openbao.service.d/restart.conf
[Unit]
StartLimitIntervalSec=0

[Service]
Restart=always
RestartSec=30
{% endhighlight %}

With it in place I repeated the test. With the policy removed, the service kept retrying every 30 seconds and port 8200 stayed closed. I restored the policy with Terraform and **didn't touch the VM**. Seventeen seconds later `bao status` reported unsealed.

### Certificate rotation without a restart

I issued a new certificate version in OCI Certificates, ran `openbao-fetch-cert` (the same job the daily timer runs), and waited 40 seconds (the default `tls_auto_reload_interval` is 30s):

{% highlight text %}
before: serial=3D048824BFAF0687E5EA00FFF25EC67CD0DB4706  notAfter=Dec 31 23:59:59 2037 GMT
after:  serial=342126382025B24D73AB4F94A50CF16503054A6F  notAfter=Mar 15 13:05:19 2027 GMT
MainPID before=44664 after=44664
{% endhighlight %}

The new serial was served by the same process. (The "before" line is the 2037 certificate from Step 3, which is how I noticed that problem.)

### Snapshots to Object Storage

`openbao-snapshot` runs daily from a timer. It uses its own token, attached to a policy that allows one thing:

{% highlight hcl %}
path "sys/storage/raft/snapshot" {
  capabilities = ["read"]
}
{% endhighlight %}

The token is periodic (`-period=24h -orphan`), and each run renews it before saving:

{% highlight bash %}
bao token renew >/dev/null
bao operator raft snapshot save "$FILE"
oci os object put --auth instance_principal --namespace "$NS" \
  --bucket-name openbao-snapshots --file "$FILE" --name "$(basename "$FILE")" --no-multipart
rm -f "$FILE"
{% endhighlight %}

The first snapshot was 22,553 bytes. The same token trying `bao kv get` got `Code: 403`. The VM trying to delete the snapshot got `404 BucketNotFound`, which is how OCI reports a missing permission on a bucket it won't confirm exists. Both match what the policies say.

There's a catch with the periodic token. If the VM is off for more than 24 hours, the token expires and the timer starts failing quietly. For a VM that's always on that's fine. Otherwise, alert when the newest object in the bucket is older than a day, or make the period longer than the longest outage you're prepared to tolerate.

### Simulating Oracle reclaiming the VM

This is the test I cared most about, because of how Always Free works. Oracle's [Always Free resources page](https://docs.oracle.com/en-us/iaas/Content/FreeTier/freetier_topic-Always_Free_Resources.htm) says idle Always Free compute instances may be reclaimed, where idle means that over 7 days the 95th percentile of CPU is under 20%, network is under 20%, and (A1 only) memory is under 20%. A secrets server is idle almost by definition. Mine used about **54 MB of RAM** on a 6 GB VM, with 128 KB of Raft data.

So I planned for losing the VM. The test:

1. `terraform apply -replace=oci_core_instance.openbao`: new VM, empty boot volume, same private IP.
2. Run the install script again. Same RPM, same certificate, same config, same KMS key.
3. `bao operator init` on the empty node to get a temporary root token, then download the latest snapshot with the instance principal and run `bao operator raft snapshot restore -force`.
4. Read the secret written before the snapshot, with the **original** root token.

{% highlight text %}
Seal Type        ocikms
Sealed           false
Cluster ID       7cf93144-a8ed-0fe6-7d2b-d53b40264db6   # same as the original cluster
$ bao kv get -mount=secret -field=password app/db
lab-1797340030
{% endhighlight %}

It took about six minutes from `-replace` to reading the secret, and most of that was `dnf`. Restoring needs no unseal keys, because the snapshot is encrypted with a root key that the same OCI KMS key unwraps. The other side of that is the real risk of this design: **if the seal key is deleted, every snapshot in the bucket is useless.** OCI keys have a pending-deletion window of 7 to 30 days. Restrict who can `manage keys` in this compartment more than anything else in the tenancy.

## What OCI Audit shows, and what it leaves out

I pulled every Audit event for the lab compartment: 418 events. The instance principal appears in two kinds:

| Event | Count | When |
|---|---|---|
| `KeyManagementService GetKey` | 23 | every OpenBao start |
| `OciCertificates GetCertificateBundleWithPrivateKey` | 3 | every `openbao-fetch-cert` run |

There were no `Encrypt` or `Decrypt` events, including the ones KMS denied during the negative test. In this lab, Audit recorded the management call made at each start, but the cryptographic operations that do the unsealing never appeared. In practice:

- **Alert on `GetCertificateBundleWithPrivateKey`** from any principal other than the OpenBao dynamic group. It's the event that shows someone downloaded your TLS private key, and it's in Audit. (Detecting unexpected principals in Audit is the same approach as in [unused IAM permissions](/oci-unused-iam-permissions/).)
- **Use `GetKey` from the instance as a startup signal.** If it shows up and the OpenBao health check stays red, something is wrong with the seal.
- **Don't count on Audit to show seal failures.** Watch the service itself instead: `bao status` from a health check, or the journal.

## What I'd change before calling this production

- **High availability.** Raft needs three voters, and A1 Flex starts at 1 OCPU, so three A1 nodes don't fit in 2 OCPU. One idea I haven't tested: one A1 node plus the two free AMD `VM.Standard.E2.1.Micro` instances (1 GB RAM each) as the other voters. At 54 MB RSS, OpenBao should fit, and 3 × 50 GB boot volumes stay under 200 GB. Until I've tried it, I'd count on the snapshot restore above as the recovery plan.
- **Authentication for workloads on OCI.** Without an OCI auth method, my pattern would be AppRole, with the `secret_id` stored as an OCI Vault secret that only that app's dynamic group can read. The instance principal gets the app to its `secret_id`, and the `secret_id` gets it a short-lived OpenBao token. It's one extra step compared with Vault's `auth/oci`, and I'd like to see a native auth method in openbao-plugins.
- **Recovery key custody.** In the lab, `init.json` sat on my laptop in a gitignored folder. In real life, encrypt each share to a different person's PGP key with `bao operator init -recovery-pgp-keys=...`.
- **Audit device.** Enable `bao audit enable file file_path=/var/log/openbao/audit.log` and ship it with the Unified Monitoring Agent to OCI Logging, which is also within the free allowance.
- **Two-pass teardown.** When I tore the lab down, OCI refused to schedule the CA for deletion because certificates still existed, even though they were already in `PENDING_DELETION` with a 30-day default. I rescheduled them to about 24 hours with the CLI. That still wasn't enough: the next day the certificates showed `DELETED` and the CA delete returned the same 409, because a certificate keeps counting for roughly another day after it's deleted. So that's about 48 hours before the CA, its HSM key and the vault can even be scheduled, plus the CA's and the vault's own pending-deletion periods (7 days minimum). Plan for that in any automation that creates throwaway CAs.

## Wrapping up

A complete OpenBao on OCI setup fits in Always Free: one A1 VM in a private subnet, auto-unseal with a free software key, TLS from a private CA, and snapshots that survive the VM being deleted. The instance principal covers every call the server makes, and each permission is scoped to one OCID. The lab found four things the docs didn't make obvious to me. OpenBao 2.7 exits instead of staying sealed when KMS is unavailable, and the packaged systemd unit gives up after three tries. OCI Certificates gives leaves the CA's 2037 expiry if you don't set a validity, and Terraform provider 9.16.0 can't set one. And Audit doesn't record the KMS crypto calls that unseal the node. The scripts, Terraform and full run log are in the [lab folder](https://github.com/vmsilvamolina/vmsilvamolina.github.io/tree/main/labs/openbao-oci-free-tier) if you want to reproduce it in your own home region.

Happy scripting!
