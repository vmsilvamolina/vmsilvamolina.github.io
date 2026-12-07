---
title: 'AWS Emulator Security Testing: What It Can and Cannot Prove'
author: Victor Silva
date: 2026-11-14T12:02:55+00:00
layout: post
permalink: /aws-emulator-security-testing/
excerpt: "AWS says not to test IAM with it. What AWS Emulator security testing can still prove, plus a fail-closed lab with Terraform and GitHub Actions."
categories:
  - AWS
  - Security
tags:
  - AWS Emulator
  - AWS
  - Terraform
  - IAM
  - GitHub Actions
  - LocalStack
  - Checkov
  - Trivy
  - devsecops
---

"Don't use AWS Emulator to test security." That sentence is in the [security page](https://docs.aws.amazon.com/emulator/latest/userguide/security.html) of the tool's own user guide, and it is the first thing anyone planning AWS Emulator security testing should read. I got to it the long way round: Pablo Pérez-Aradros published a [Spanish introduction to the emulator](https://pabpereza.dev/blog/aws_emulator_probar_aws_en_local_gratis) that made me want to move my S3 guardrail tests off a sandbox account, and I went to the docs to see how much of that plan would survive.

About half of it does. The emulator is a good place to check what configuration the API stored, to exercise remediation code, and to run a scanner-plus-apply loop in CI with no AWS secrets anywhere. It is a bad place, by AWS's own description, to decide whether a policy allows or denies something. This post draws that line, then builds a small lab on the safe side of it: a local harness for an S3 exposure guardrail that refuses to run against anything except the emulator.

One caveat before anything else. Everything here was written against **v1.0.367, on 14 November 2026**, from the documentation, the repository, the fidelity data attached to that release and the open GitHub issues. I have not included terminal output, because the tool ships several releases a day and pasted output would be stale before you read it. Where the docs state an expected result, I say so. Where they don't, you record what your version does.

## What AWS Emulator is and how it runs locally

[AWS Emulator](https://github.com/aws/aws-emulator) was [announced on 11 November 2026](https://aws.amazon.com/about-aws/whats-new/2026/11/aws-emulator-now-available/). It is a single Rust binary that answers AWS API calls on your machine. You can test AWS locally without an account, without an auth token and without a paid tier; the licence is CC0-1.0 (the `vendor/` directory is Apache-2.0).

The operational facts that matter for the rest of this post, all from the [user guide](https://docs.aws.amazon.com/emulator/latest/userguide/what-is-service.html):

- It serves HTTPS on `127.0.0.1:9297` and requires SigV4 by default.
- State lives in memory. Stop the process and it is gone. There is no reset route, so resetting means restarting.
- There is one account, `000000000000`, and no isolation by Region or account.
- It runs natively on Linux only (RPM and Deb, x86_64 and aarch64). On macOS and Windows you run it in Docker, from an image you build yourself; there is no prebuilt image ([issue #14](https://github.com/aws/aws-emulator/issues/14)).
- Telemetry is on by default. You opt out with `--telemetry off` or `EMULATOR_TELEMETRY=off`. The docs say no payloads, ARNs or credentials are collected.

The [CLI reference](https://docs.aws.amazon.com/emulator/latest/userguide/cli-reference.html) is short: `-b/--bind`, `-p/--port`, `-a/--auth on|off`, `-t/--telemetry on|off`, `--idle-timeout <seconds>` and `-v`. The only control route is `GET /__admin/health`.

Then there is how it was built. According to [Werner Vogels](https://www.allthingsdistributed.com/2026/11/aws-emulator-and-the-engineers-job-when-agents-write-the-code.html), all the code was written and tested by agents, working from more than 400 Smithy models covering over 200 services. The repo accepts issues and no pull requests. The package stream is labelled LTS, which I find a generous name for something that publishes several patch releases a day; the [versioning page](https://docs.aws.amazon.com/emulator/latest/userguide/versioning.html) adds that security fixes land only in the latest release and may be breaking. Pin your version and expect to move the pin often.

## What AWS says not to test with AWS Emulator

The security page lists what you should not test with the emulator: IAM policies, permissions boundaries, resource policies, KMS key policies, cross-account or cross-Region access, "or any other security control". It then explains why, and these three quotes are the ones I would print and tape to the monitor:

> Some services in the emulator evaluate IAM policies for IAM users and roles that you create in the emulator, but not the same way as AWS.

> The emulator never denies a request signed with its own key. It doesn't check AWS KMS key policies or Amazon S3 bucket policies.

> A request that AWS denies might succeed in the emulator. A request that AWS allows might fail.

The third one is the important one. An emulator that was only too permissive would at least give you trustworthy denials. This one can be wrong in both directions, so neither an allow nor a deny tells you anything about AWS.

The same page mentions that Lambda function code runs unsandboxed, with your user's permissions. Keep that in mind when we get to the remediation function; it is one more reason I run the thing in a container.

### How much of the API actually works

Each release has a `scores.json.gz` attached, produced by the public [evaluation suite](https://github.com/aws/aws-emulator-evaluation-suite). For v1.0.367 it records 43,548 tests with 28,157 passing, about 65%. The services a security engineer cares about:

| Service | Passing / total | Pass rate |
|---|---|---|
| `iam` | 805 / 1,238 | 65% |
| `sts` | 157 / 261 | 60% |
| `s3` | 2,053 / 2,845 | 72% |
| `s3control` | 44 / 77 | 57% |
| `kms` | 422 / 510 | 83% |
| `secretsmanager` | 344 / 444 | 77% |
| `eventbridge` | 755 / 968 | 78% |
| `lambda` | 1,903 / 3,021 | 63% |
| `cloudtrail` | 141 / 185 | 76% |
| `configservice` | 188 / 237 | 79% |
| `cloudformation` | 940 / 4,282 | 22% |

Read these as API-shape fidelity. A passing KMS test means the call round-trips the way the suite expects; it says nothing about whether a key policy would be enforced.

### A contradiction you should know about

The docs say S3 bucket policies are not checked. The evaluation suite has a test named `s3.bucket-policy-deny-enforcement` that passes in v1.0.367, and it asserts that an explicit `Deny` with `Principal: "*"` blocks `GetObject` even for the bucket owner.

Both cannot be fully true. My reading is that the implementation moves faster than the documentation, enforcement is partial, and it changes between releases. For planning purposes the docs are the contract: if they say a control is not evaluated, a test that happens to show it being evaluated today is not something to build on.

### Gaps confirmed by failing tests

The repo keeps a folder called [`issues/things-that-do-not-work/`](https://github.com/aws/aws-emulator/tree/main/issues/things-that-do-not-work), which is refreshingly direct. Between that and the failing tests:

- `SimulateCustomPolicy` and `SimulatePrincipalPolicy` return bodies that differ from AWS.
- A read granted only by the bucket policy is never authorized. That is the same-account union of identity and resource policy, one of the first things people get wrong in real IAM.
- Most permissions boundary tests fail.
- No "AWS API Call via CloudTrail" event ever reaches an EventBridge rule, and `LookupEvents` has gaps. Event-driven detection cannot be tested end to end.
- Lambda invokes only `python*` and `nodejs*` runtimes; others return 502. As of 13 November the SDK available inside a function had a limited service catalog: `s3`, `events`, `config`, `sns`, `sqs`, `secretsmanager`, `ssm`, `logs` and `lambda` were there, while `iam`, `kms`, `sts`, `securityhub` and `cloudtrail` were not.
- S3 Control is unreachable from SDKs because the account ID goes into the host name. Account-level Public Access Block cannot be tested.
- Terraform is not covered by the public fidelity suite at all.

## The trust boundary: what AWS Emulator security testing can prove

Here is the split I ended up with.

| The emulator can show | You still need real AWS for |
|---|---|
| The configuration state the API stored after an apply | IAM, resource and KMS key policy decisions |
| That remediation code makes the right calls and leaves the right state | Permissions boundaries |
| A scanner + apply + assert loop on every pull request | Cross-account and cross-Region access |
| CI that holds no AWS credentials | CloudTrail-driven detection, end to end |
| | Account-level S3 Public Access Block |

What passes and is worth using: bucket-level Public Access Block, default encryption, ownership controls, versioning, object lock, bucket policy round trips and `GetBucketPolicyStatus`; KMS grants, rotation and key policy round trips; EventBridge rules with Lambda targets, including custom buses; Config rule evaluation; Secrets Manager resource policies and rotation Lambda invocation.

IAM Access Analyzer's `ValidatePolicy` and `CheckNoPublicAccess` also pass their tests. On AWS those APIs sit on top of automated reasoning, so I treat an emulator answer as proof that my harness calls the API correctly, and nothing more.

## Building a fail-closed AWS Emulator lab

You need Docker, the AWS CLI v2, Terraform, Checkov, Trivy and `jq`. No AWS account.

### Step 1: Run it on loopback, telemetry off

On macOS the image is yours to build. This Dockerfile is the one from the [Docker getting-started page](https://docs.aws.amazon.com/emulator/latest/userguide/getting-started-docker.html):

{% highlight dockerfile %}
FROM public.ecr.aws/amazonlinux/amazonlinux:2023-minimal
ADD https://downloads.aws.com/aws-emulator/packages/aws-emulator/LTS/latest/aws-emulator-x86_64.rpm /tmp/aws-emulator.rpm
RUN rpm -i /tmp/aws-emulator.rpm && rm /tmp/aws-emulator.rpm \
    && mkdir -p /home/emulator && chown 1000 /home/emulator
USER 1000
ENV HOME=/home/emulator
EXPOSE 9297
ENTRYPOINT ["aws-emulator", "-b", "0.0.0.0"]
{% endhighlight %}

On Apple silicon, swap `x86_64.rpm` for `aarch64.rpm`. To pin a release, replace `latest/aws-emulator-x86_64.rpm` with `aws-emulator-<version>-1-x86_64.rpm`; the available versions are listed in [`versions.json`](https://downloads.aws.com/aws-emulator/packages/aws-emulator/LTS/versions.json).

{% highlight bash %}
docker build -t aws-emulator .
mkdir -p ~/.aws/emulator
PORT=9297
docker run --rm --memory=2g --memory-swap=2g -p 127.0.0.1:$PORT:$PORT \
  -e HOME="$HOME" -v "$HOME/.aws/emulator:$HOME/.aws/emulator" \
  aws-emulator -p $PORT --telemetry off --idle-timeout 1800
{% endhighlight %}

The `127.0.0.1:` prefix on `-p` is doing real work. The entrypoint binds `0.0.0.0` inside the container, so `-p 9297:9297` on its own would publish an API that hands out working credentials files to your whole LAN.

The docs put idle memory at about 160 MiB. With the 2 GiB cap, a runaway test makes the container exit with code 137 and the state goes with it, which for a disposable test target is the behaviour I want.

The volume mount is there for credentials. Each run generates a fresh key pair whose access key ID starts with `EMULATOR`, writes it with mode 0600 to `~/.aws/emulator/<port>/emulator_credentials`, and deletes it on a clean stop. A request signed with any other key gets `AccessDenied` with the message "Sign the request with the emulator credentials". The TLS certificate is self-signed, regenerated on every start, and its SANs are only `localhost`, `127.0.0.1` and `::1` ([issue #23](https://github.com/aws/aws-emulator/issues/23)).

### Step 2: A shell that fails closed

This is the part of the lab I care most about. The emulator being wrong about IAM is a documented limitation. A "local" test that quietly runs against a real account because one variable was missing is an incident.

Save this as `emulator.env`. The variables come from the [SDK configuration page](https://docs.aws.amazon.com/emulator/latest/userguide/point-sdk-to-emulator.html):

{% highlight bash %}
unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN AWS_PROFILE
export AWS_ENDPOINT_URL=https://127.0.0.1:9297
export AWS_SHARED_CREDENTIALS_FILE=~/.aws/emulator/9297/emulator_credentials
export AWS_CONFIG_FILE=~/.aws/emulator/9297/config
export AWS_CA_BUNDLE=~/.aws/emulator/9297/ca.pem
export AWS_EC2_METADATA_DISABLED=true
export AWS_DISABLE_HOST_PREFIX_INJECTION=true
export AWS_REGION=us-east-1
export AWS_DEFAULT_REGION=us-east-1
{% endhighlight %}

The guard below is mine, and every script in the lab starts with it:

{% highlight bash %}
source ./emulator.env

curl -sf --cacert "$AWS_CA_BUNDLE" https://127.0.0.1:9297/__admin/health   # expect: ok
[ "$(aws sts get-caller-identity --query Account --output text)" = "000000000000" ] \
  || { echo "NOT the emulator, aborting"; exit 1; }
{% endhighlight %}

The health route returns `ok` according to the docs, and the account is always `000000000000`. If either check fails, nothing else runs.

Use `127.0.0.1`, not `localhost`. With `localhost` the JavaScript, Java and Go SDKs put the bucket name in the host name, and the emulator rejects that.

Each variable has a failure mode worth understanding:

- **`AWS_ENDPOINT_URL`** is the only thing pointing your tools at the emulator. Forget it and every call goes to real AWS with whatever credentials the SDK can find. That is why the first line unsets the usual credential variables, and why the account check exists.
- **`AWS_CONFIG_FILE`** replaces your normal config for that shell. Your profiles, SSO sessions and default Region are invisible until you close it.
- **`AWS_CA_BUNDLE`** replaces the trust store. A shell with this set cannot complete a TLS handshake with real AWS, which is a nice second lock as long as the variable is set and an annoying mystery if you forget it is.
- **`AWS_DISABLE_HOST_PREFIX_INJECTION=true`** breaks some operations on real AWS. If it leaks into your day-to-day shell you will lose time working out why.

So keep this in a dedicated terminal, or in a direnv-style file scoped to the lab directory. Don't put any of it in `~/.zshrc`. And if the reason you want a local target is that long-lived keys are sitting in your profile, [the post on leaked AWS access keys](/leaked-aws-access-keys-detect-remediate/) covers getting rid of them.

### Step 3: AWS Emulator with Terraform and a provider-level account guard

The shell guard protects scripts. Terraform gets its own, inside the provider block, so it holds even when someone runs `terraform apply` from a shell that never sourced the env file.

{% highlight hcl %}
terraform {
  required_providers {
    aws = { source = "hashicorp/aws", version = "< 6.23.0" } # emulator issue #56
  }
}

provider "aws" {
  region              = "us-east-1"
  s3_use_path_style   = true
  allowed_account_ids = ["000000000000"]
}

resource "aws_s3_bucket" "logs" { bucket = "amzn-s3-demo-bucket" }

resource "aws_s3_bucket_public_access_block" "logs" {
  bucket                  = aws_s3_bucket.logs.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "logs" {
  bucket = aws_s3_bucket.logs.id
  rule {
    apply_server_side_encryption_by_default { sse_algorithm = "aws:kms" }
  }
}
{% endhighlight %}

`allowed_account_ids` makes the provider call STS and stop if the account is not in the list. No real AWS account has the ID `000000000000`, so this configuration cannot plan against one.

Prove the guard works before you rely on it. Change the value to `["111111111111"]` and run `terraform plan`; the provider should refuse because the emulator's account is not allowed. Put it back afterwards. A guard you have never seen fire is an assumption.

Using AWS Emulator with Terraform has two known problems, and I would rather you hear them now than after an hour of debugging:

1. Provider 6.23.0 and later tag buckets through S3 Control, which cannot reach the emulator. That is the reason for the version pin ([issue #56](https://github.com/aws/aws-emulator/issues/56), open).
2. `aws_s3_bucket` was reported failing with auth on, because the provider's anonymous `HeadBucket` gets a 403 ([issue #353](https://github.com/aws/aws-emulator/issues/353), reported on 1.0.338, open). The reporter's workaround was starting the emulator with `-a off`. I don't know whether 1.0.367 fixes it. If you hit it and use the workaround, leave the loopback bind and the account guard in place; with auth off they are the only locks left.

Remember that Terraform is outside the public fidelity suite, so nobody is measuring regressions here except you.

### Step 4: Static scan and runtime assertions in one loop

{% highlight bash %}
checkov -d . --framework terraform --compact
trivy config .
terraform apply -auto-approve

aws s3api get-public-access-block --bucket amzn-s3-demo-bucket
aws s3api get-bucket-encryption   --bucket amzn-s3-demo-bucket
aws s3api get-bucket-policy-status --bucket amzn-s3-demo-bucket
{% endhighlight %}

Checkov and Trivy read HCL. They tell you what the code says. The three `get-` calls ask a different question: what did the API store once the provider finished translating that code into requests? Most days the answers match. The days they don't are the reason to have both: a provider upgrade that changes a default, a resource split across two blocks where one silently wins, a `count` that evaluated to zero.

I use Trivy here and not tfsec, whose last release was on 2 May 2025. If you are still on the setup from my old post on [tfsec static analysis for Terraform](/tfsec-terraform-security-static-analysis/), the [Trivy in GitHub Actions](/trivy-github-actions-container-iac-scanning/) one is the migration path. For Checkov, the post on [Checkov custom policies for Terraform](/checkov-custom-policies-azure-terraform/) is written for Azure but the mechanics are identical.

For CI the assertions need to fail the build, so here they are as `tests/run.sh`:

{% highlight bash %}
#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
source ./emulator.env

curl -sf --cacert "$AWS_CA_BUNDLE" https://127.0.0.1:9297/__admin/health >/dev/null
[ "$(aws sts get-caller-identity --query Account --output text)" = "000000000000" ] \
  || { echo "NOT the emulator, aborting"; exit 1; }

BUCKET=amzn-s3-demo-bucket

checkov -d . --framework terraform --compact
trivy config --exit-code 1 .
terraform init -input=false
terraform apply -auto-approve -input=false

pab=$(aws s3api get-public-access-block --bucket "$BUCKET" \
  --query 'PublicAccessBlockConfiguration.[BlockPublicAcls,IgnorePublicAcls,BlockPublicPolicy,RestrictPublicBuckets]' \
  --output text | tr '\t' ' ')
[ "$pab" = "True True True True" ] || { echo "PAB drift: $pab"; exit 1; }

sse=$(aws s3api get-bucket-encryption --bucket "$BUCKET" \
  --query 'ServerSideEncryptionConfiguration.Rules[0].ApplyServerSideEncryptionByDefault.SSEAlgorithm' \
  --output text)
[ "$sse" = "aws:kms" ] || { echo "Encryption drift: $sse"; exit 1; }

echo "guardrail state OK"
{% endhighlight %}

### Step 5: A remediation Lambda driven by a fixture

Configuration checks are half a guardrail. The other half is the function that puts the Public Access Block back when someone removes it. The handler is short on purpose and only talks to `s3`, because of the in-function SDK catalog described earlier:

{% highlight python %}
# handler.py
import boto3

s3 = boto3.client("s3")


def handler(event, context):
    # Accept the EventBridge envelope or the bare CloudTrail record
    detail = event.get("detail", event)
    if detail.get("eventName") != "DeletePublicAccessBlock":
        return {"skipped": detail.get("eventName")}

    bucket = detail["requestParameters"]["bucketName"]
    s3.put_public_access_block(
        Bucket=bucket,
        PublicAccessBlockConfiguration={
            "BlockPublicAcls": True,
            "IgnorePublicAcls": True,
            "BlockPublicPolicy": True,
            "RestrictPublicBuckets": True,
        },
    )
    return {"remediated": bucket}
{% endhighlight %}

`create-function` needs a role ARN, so create a role in the emulator. The trust policy is there to satisfy the API. It is not what is being tested, and for the reasons in the security page, it couldn't be.

{% highlight bash %}
aws iam create-role --role-name s3guard-lambda \
  --assume-role-policy-document '{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"lambda.amazonaws.com"},"Action":"sts:AssumeRole"}]}'

zip function.zip handler.py
aws lambda create-function --function-name s3guard-remediate \
  --runtime python3.12 --handler handler.handler \
  --role arn:aws:iam::000000000000:role/s3guard-lambda \
  --zip-file fileb://function.zip
{% endhighlight %}

The fixture, `fixtures/delete-pab.json`, is shaped like the event EventBridge delivers for a CloudTrail-recorded call, trimmed to the fields the handler reads plus a few for realism:

{% highlight json %}
{
  "version": "0",
  "detail-type": "AWS API Call via CloudTrail",
  "source": "aws.s3",
  "account": "000000000000",
  "region": "us-east-1",
  "detail": {
    "eventVersion": "1.09",
    "eventSource": "s3.amazonaws.com",
    "eventName": "DeletePublicAccessBlock",
    "awsRegion": "us-east-1",
    "userIdentity": {
      "type": "IAMUser",
      "arn": "arn:aws:iam::000000000000:user/someone-in-a-hurry"
    },
    "requestParameters": {
      "bucketName": "amzn-s3-demo-bucket",
      "publicAccessBlock": ""
    }
  }
}
{% endhighlight %}

Why a fixture and not the real event? Two reasons. The emulator never produces CloudTrail-sourced events, so deleting the block will not trigger anything by itself. And you can't fake one through the front door on AWS either, because `PutEvents` rejects entries whose source starts with `aws.`.

Break the bucket, invoke with the fixture, check again:

{% highlight bash %}
aws s3api delete-public-access-block --bucket amzn-s3-demo-bucket

aws lambda invoke --function-name s3guard-remediate \
  --cli-binary-format raw-in-base64-out \
  --payload file://fixtures/delete-pab.json out.json
cat out.json

aws s3api get-public-access-block --bucket amzn-s3-demo-bucket
{% endhighlight %}

The last call should show all four settings back to `true`. If the function errors because the in-function client cannot be created or cannot reach the emulator, check the Lambda section of the docs for your version; that catalog was changing day to day when I read it.

Now put EventBridge in the path. The rule matches a custom source, `lab.s3guard`, since the `aws.s3` one is off limits:

{% highlight bash %}
aws events put-rule --name s3guard-pab-deleted \
  --event-pattern '{"source":["lab.s3guard"],"detail":{"eventName":["DeletePublicAccessBlock"]}}'

aws lambda add-permission --function-name s3guard-remediate \
  --statement-id events-invoke --action lambda:InvokeFunction \
  --principal events.amazonaws.com \
  --source-arn arn:aws:events:us-east-1:000000000000:rule/s3guard-pab-deleted

aws events put-targets --rule s3guard-pab-deleted \
  --targets Id=remediate,Arn=arn:aws:lambda:us-east-1:000000000000:function:s3guard-remediate

aws s3api delete-public-access-block --bucket amzn-s3-demo-bucket

aws events put-events --entries "$(jq -c \
  '[{Source:"lab.s3guard", DetailType:"S3 guardrail fixture", Detail:(.detail|tostring)}]' \
  fixtures/delete-pab.json)"

aws s3api get-public-access-block --bucket amzn-s3-demo-bucket
{% endhighlight %}

Delivery is asynchronous, so give it a moment before the final check, or poll.

Be clear about what this proved: the pattern matches the event shape, the target wiring is right, and the handler restores the state. It did not prove that CloudTrail emits the event, that the real rule's `aws.s3` pattern matches it, or that the function's execution role is allowed to call `PutPublicAccessBlock`. In production the rule source is different from the one you tested. I keep the event pattern in a variable so the only difference between lab and production is that one string, and I still run the whole thing once in a sandbox account before trusting it.

### Step 6: Watch the IAM boundary yourself

It is worth ten minutes to see the limitation with your own eyes. Create a user who is denied everything, give it a key, and repeat an S3 read with that key and with the emulator's.

{% highlight bash %}
aws iam create-user --user-name denied
aws iam put-user-policy --user-name denied --policy-name deny-all \
  --policy-document '{"Version":"2012-10-17","Statement":[{"Effect":"Deny","Action":"*","Resource":"*"}]}'

creds=$(aws iam create-access-key --user-name denied \
  --query 'AccessKey.[AccessKeyId,SecretAccessKey]' --output text)

# As the denied user
AWS_ACCESS_KEY_ID=$(echo "$creds" | cut -f1) \
AWS_SECRET_ACCESS_KEY=$(echo "$creds" | cut -f2) \
  aws s3api get-public-access-block --bucket amzn-s3-demo-bucket

# As the emulator key
aws s3api get-public-access-block --bucket amzn-s3-demo-bucket
{% endhighlight %}

Write down both results and the emulator version. I am not going to tell you what you will see, because the docs allow more than one outcome. The call with the emulator key will succeed; "the emulator never denies a request signed with its own key" is unambiguous. The call as `denied` could be refused by the service's partial IAM evaluation, could be refused because the key is not the emulator's own, or could go through. On AWS it is an explicit deny and the answer is never in doubt.

Whatever your version does, it is not evidence about AWS. Run the same thing next week and it may differ.

For questions about AWS Emulator IAM policies, then, go where the real evaluation engine is. IAM Access Analyzer's policy validation and custom policy checks, called against real AWS, reason about the policy document itself. The IAM policy simulator evaluates identity policies, boundaries and resource policies for specific actions. Neither replaces making the actual request from the actual principal in a sandbox account, which is still how I confirm a deny before calling a control done. If you are writing those policies now, the post on [least-privilege IAM for AWS Secrets Manager with Terraform](/aws-secrets-manager-terraform-least-privilege/) has the pattern I use for scoping and testing them.

### Step 7: A GitHub Actions job with zero AWS secrets

This is where the emulator pays for the setup. The GitHub Actions regression job below runs on every pull request, including ones from forks, because there is nothing in it to steal. On Linux runners the package installs natively, so no Docker build is needed.

{% highlight yaml %}
name: s3-guardrail
on: [pull_request]

permissions:
  contents: read
jobs:
  s3-guardrail:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - name: Install AWS Emulator (verified)
        run: |
          F=aws-emulator_amd64.deb
          B=https://downloads.aws.com/aws-emulator/packages/aws-emulator/LTS/latest
          curl -fsSLO $B/$F && curl -fsSLO $B/$F.sig
          curl -fsSLo k.asc https://downloads.aws.com/keys/gpg/current.asc && gpg --import k.asc
          gpg --verify $F.sig $F
          sudo apt-get install -y ./$F
      - name: Start emulator
        run: |
          aws-emulator --telemetry off --idle-timeout 600 > emulator.log 2>&1 &
          for i in $(seq 30); do
            curl -sf --cacert ~/.aws/emulator/9297/ca.pem https://127.0.0.1:9297/__admin/health && break
            sleep 1
          done
      - name: Security regression tests
        run: ./tests/run.sh
{% endhighlight %}

You will need steps that install Terraform, Checkov and Trivy before the last one; I left them out to keep the emulator-specific part readable.

Three things about this workflow.

`gpg --verify` only tells you the package was signed by the key you just downloaded from the same host. The check that matters is the key's fingerprint. The [Linux install page](https://docs.aws.amazon.com/emulator/latest/userguide/getting-started-linux.html) gives it as `98BC F336 A3BE 53B7 34E9 67C5 2E5B F49B D940 F624`. Compare what `gpg --show-keys --with-fingerprint k.asc` prints against that page, not against this post, then hard-code the comparison into the step so the job fails if the key ever changes.

`latest/` drifts several times a day. A job that passed this morning can fail this afternoon with no change on your side. Pin a version from `versions.json` and bump it deliberately, the same way you would bump a provider.

Don't move the emulator into a service container or a sidecar to tidy things up. The certificate's SANs cover only `localhost`, `127.0.0.1` and `::1`, so any layout where the tests reach it by a container host name fails TLS (issue #23 again). Same runner, loopback, done.

The idea is the one behind [Azure workload identity federation for GitHub Actions](/azure-workload-identity-federation-github-actions/): the safest secret in CI is the one that isn't there. Federation gets you there for deployments. For this class of regression test you don't need a cloud identity at all.

## Is AWS Emulator a LocalStack alternative?

For this use case, mostly yes, with one large exception.

| Tool | Licence / access | Notes |
|---|---|---|
| AWS Emulator | CC0-1.0, no account or token | Docs say not to test security controls with it |
| LocalStack | Auth token required since 23 March 2026, CI included ([details](https://blog.localstack.cloud/localstack-single-image-next-steps/)) | OSS repo archived, last open-source tag v4.14.0 (26 Feb 2026). [IAM enforcement](https://docs.localstack.cloud/aws/capabilities/security-testing/iam-policy-enforcement/) with `ENFORCE_IAM=1` on paid plans |
| [MiniStack](https://github.com/ministackorg/ministack) | MIT | Auth is opt-in with `AUTH=true` |
| [floci](https://github.com/floci-io/floci) | MIT | |
| Moto | Apache-2.0 | |

The exception is IAM. LocalStack sells policy enforcement as a feature and documents it as a security testing capability; AWS Emulator documents the opposite. If local IAM enforcement is what you were paying for, the new tool does not replace it. I have not verified how Moto or floci behave on that front, so I am not going to characterise them.

## Things I would do from day one

**Fail closed in two places.** The account check in the shell and `allowed_account_ids` in the provider cover different mistakes. Keep both.

**Pin the emulator like a dependency.** Record the version next to every result you care about. "Passed on the emulator" without a version number is close to meaningless at this release cadence.

**Assert state, never authorization.** If a test's name contains "denied", "cannot" or "is not allowed to", it belongs in a sandbox account.

**Keep fixtures honest.** Capture one real CloudTrail event from a sandbox account and trim it; don't write them from memory. The lab's fixture is hand-built from the documented shape and should be replaced with a captured one before you depend on it.

**Run it in a container even on Linux** if you load Lambda code you didn't write. Unsandboxed means unsandboxed.

**Bind to loopback, always.** Especially if you ever start it with `-a off`.

## Wrapping up

The lab ends with a bucket whose stored configuration is asserted after every apply, a remediation function exercised by fixture both directly and through an EventBridge rule, and a pull-request job that holds no AWS credentials and cannot plan against a real account. All of that sits on the side of the line the docs allow.

On the other side are the questions that need a real account: whether the function's role can make the call, whether the boundary holds, whether CloudTrail delivers the event that starts it all. Those stay in a sandbox account. I am going to re-run the Step 6 experiment every few releases and watch the `iam` numbers in `scores.json.gz`, mostly out of curiosity about how far partial enforcement goes. The security page will tell you if the contract ever changes.

Happy scripting!
