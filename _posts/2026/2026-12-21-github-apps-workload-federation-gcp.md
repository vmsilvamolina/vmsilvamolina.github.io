---
title: 'GitHub App Workload Federation: Keyless Tokens Tested on GCP'
author: Victor Silva
date: 2026-12-21T20:25:20+00:00
layout: post
permalink: /github-apps-workload-federation-gcp/
excerpt: "GitHub Apps now trust Actions OIDC instead of private keys. I tested it with a keyless GCP drift bot: a stolen 5-minute token minted a 1-hour App token."
categories:
  - Security
  - DevOps
  - GCP
tags:
  - github-apps
  - github-actions
  - workload-federation
  - oidc
  - workload-identity-federation
  - gcp-iam
  - supply-chain-security
  - keyless
---

I took an OIDC token out of a GitHub Actions job, encrypted it, downloaded it to my laptop and sent it to the GitHub API. It had 287 seconds left. GitHub accepted it, and I used it to mint an installation token for my GitHub App with `contents`, `issues` and `pull_requests` all set to write, valid for one hour. No workflow was running anymore. Nobody had the App's private key.

That's the part of GitHub's new [workload federation for GitHub Apps](https://blog.github.com/changelog/2026-12-18-github-apps-now-trust-actions-workflows-as-credentials/) that the announcement doesn't spell out, and it's the reason this post is longer than "delete your `.pem`, add `id-token: write`". The feature is good. It removes a long-lived key that lives in Actions secrets, gets copied to laptops and never rotates. But the trust it creates is a trust in *a workflow*, and anything that can run inside that workflow's job inherits it.

Everything below comes from a lab I ran on 21 December 2026 in a throwaway GitHub org and an empty GCP project. The scenario is a DevSecOps bot that needs two identities at once, which is where this feature actually pays off.

## What changed on 18 December

Before, a workflow that needed to act as a GitHub App did this:

1. Read the App's private key from an Actions secret.
2. Sign a JWT with it.
3. Exchange the JWT for an installation access token (one hour).

The installation token was always short-lived. The key that produced it never was. Whoever had the `.pem` file was the App, from any machine, forever, until someone deleted the key.

Now the App can trust a specific workflow instead. You create a **workload federation policy** on the App that names a repository, a workflow file, a branch and a set of trigger events. A job that matches it requests an OIDC token with audience `https://github.com/login/oauth`, sends it with the App's client ID, and gets an installation token back. With `actions/create-github-app-token` v3.5.0 or later, the change in the workflow is removing one input:

{% highlight yaml %}
permissions:
  id-token: write
steps:
  - uses: actions/create-github-app-token@acaece7d8da19e4b5d04e168913c70a76932682e # v3.5.0
    with:
      client-id: ${{ vars.APP_CLIENT_ID }}    # no private-key
{% endhighlight %}

The preview has real limits, and they shaped the lab:

- The App must be **private and owned by an organization**, and the workflow must run in that same organization.
- GitHub Actions is the only issuer for now.
- Up to **10 policies per App**, each one trusting one workflow file, in one repository, on one branch.
- Only five REST endpoints accept the OIDC token: create an installation token, get the authenticated App, and get its org, repo or user installation. Anything else still needs a JWT signed with the private key.

## The lab: an IAM drift bot with no stored credentials

I wanted a job that needed both a cloud identity and a GitHub App identity, because that's the setup where people currently end up with two secrets in one repo. So I built a drift detector:

{% highlight text %}
fed-lab-platform  (iam-drift.yml, branch main)
   |
   |-- OIDC token, aud = GCP provider  --> GCP STS --> read the project's IAM policy
   |
   |-- OIDC token, aud = github.com/login/oauth --> GitHub App --> pull request
                                                                    in fed-lab-iam-baseline
{% endhighlight %}

A scheduled workflow reads the live IAM policy of a GCP project, compares it with an approved baseline stored as JSON in another repository, and if they differ it opens a pull request in that repository with the diff. Merging accepts the change. Closing it means someone should revert the binding in GCP.

The second repository is the reason the App exists at all. `GITHUB_TOKEN` is scoped to the repository that runs the workflow. It can't open a pull request somewhere else, and a personal access token for that is exactly the kind of credential we're trying to get rid of.

Two details about my environment changed the design. My only GCP billing account is closed, so anything that needs billing (Artifact Registry, Cloud Run, Secret Manager) was out. IAM, the Security Token Service, Resource Manager and Logging all worked in a project with billing disabled, so the whole lab cost nothing. And the org I used is on GitHub's Free plan, which doesn't offer rulesets or environment protection on private repositories. I'll come back to why that matters.

## The GCP side: direct federation, numeric IDs, one label

I covered the basics of [Workload Identity Federation for GitHub Actions on GCP](/gcp-workload-identity-federation-github-actions/) before, including why the condition should use numeric IDs. This time I wanted two things that post didn't do: no service account at all, and a binding that depends on *which workflow* is calling, not only which repository.

{% highlight hcl %}
resource "google_iam_workload_identity_pool_provider" "platform" {
  workload_identity_pool_id          = google_iam_workload_identity_pool.github.workload_identity_pool_id
  workload_identity_pool_provider_id = "platform-repo"

  # Admission: numeric IDs survive renames and cannot be re-registered by someone else.
  attribute_condition = join(" && ", [
    "assertion.repository_owner_id == '${var.github_org_id}'",
    "assertion.repository_id == '${var.github_repo_id}'",
    "assertion.ref == 'refs/heads/main'",
  ])

  # Authorization: collapse workflow_ref into one label that IAM can bind to.
  attribute_mapping = {
    "google.subject"     = "assertion.sub"
    "attribute.pipeline" = "assertion.workflow_ref == '${var.trusted_workflow_ref}' ? 'iam-drift' : 'none'"
  }

  oidc {
    issuer_uri = "https://token.actions.githubusercontent.com"
  }
}

# Direct federation: no service account to impersonate, no key to create.
resource "google_project_iam_member" "drift_reader" {
  project = var.project_id
  role    = "roles/iam.securityReviewer"
  member  = "principalSet://iam.googleapis.com/${google_iam_workload_identity_pool.github.name}/attribute.pipeline/iam-drift"
}
{% endhighlight %}

The CEL ternary in the mapping is the trick. `workflow_ref` looks like `CloudPatrol/fed-lab-platform/.github/workflows/iam-drift.yml@refs/heads/main`, which is awkward to put inside a `principalSet` URI. Mapping it to a short label keeps the IAM member readable, and every other workflow in the repo gets `pipeline = none`, which matches no binding.

So GCP checks in two places. The **attribute condition** decides who gets into the pool at all (my org, my repo, `main`). The **IAM binding** decides what they can do once inside (only `iam-drift.yml` can read IAM). The tests below hit both.

One thing that cost me a retry: on a brand-new project, my own user, with `roles/owner`, got `Permission 'iam.workloadIdentityPools.create' denied` for a few minutes after the project was created. During that window `gcloud iam workload-identity-pools create` worked while `list` still returned 403. It's IAM propagation, not a missing permission. If you create the project and the pool in the same pipeline, add a retry.

## The GitHub side: App, installation, policies

The App itself is ordinary: private ("Only on this account"), webhook off, and three repository permissions with read and write: Contents, Pull requests and Issues. The bot never uses Issues. I added it on purpose to see whether it would leak into tokens that don't need it (it did, see further down).

Policies live under the App's settings: **Credentials → Workload federation → New policy**. The form has two steps. The first is just a name and the issuer, which is filled in for GitHub Actions:

<img src="/assets/images/postsImages/GH_Federation_01.webp" class="alignnone" alt="New workload federation policy, step 1: policy name iam-drift and issuer type GitHub Actions with the default issuer URL">

The second is where the trust is defined:

<img src="/assets/images/postsImages/GH_Federation_02.webp" class="alignnone" alt="New workload federation policy, step 2: repository fed-lab-platform, workflow file .github/workflows/iam-drift.yml, branch main, two selected trigger events, read-only audience and an empty additional claims section">

A few things the docs leave vague that the form answers. The workflow file is the **full path**, `.github/workflows/iam-drift.yml`, not the file name. The branch comes from a picker, so you never type `refs/heads/`. The audience is shown but can't be changed. And **Additional claims** has both a list of standard claims and a free-form custom claim, which is where `environment` or `actor` would go.

I created three policies against the same repository and branch:

| Policy | Workflow file | Events |
|---|---|---|
| `iam-drift` | `.github/workflows/iam-drift.yml` | `schedule`, `workflow_dispatch` |
| `probes` | `.github/workflows/probes.yml` | `workflow_dispatch` |
| `chatops` | `.github/workflows/chatops.yml` | All events (deliberately loose) |

<img src="/assets/images/postsImages/GH_Federation_03.webp" class="alignnone" alt="Credentials page of the GitHub App with the Workload federation tab marked Preview and three policies: iam-drift, probes and chatops">

My first attempt at creating a policy failed, and I didn't capture the error. At that point the App was installed only on the baseline repository. After I added the platform repository to the installation, all three policies saved. The repository picker says it "only shows repositories you have access to", which is about my access rather than the App's, so I can't tell you whether that installation change was required. If your policy won't save, it's the first thing I'd try.

## The drift workflow

This is the whole bot. There's no `actions/checkout`: the job runs no code from the repository, which keeps the list of things that can touch the OIDC token short.

{% highlight yaml %}
name: iam-drift
on:
  schedule:
    - cron: "17 6 * * 1"
  workflow_dispatch:

permissions: {}

jobs:
  drift:
    runs-on: ubuntu-latest
    permissions:
      id-token: write
    env:
      GCP_PROJECT: ${{ vars.GCP_PROJECT }}
      BASELINE: ${{ github.repository_owner }}/${{ vars.BASELINE_REPO }}
    steps:
      - name: Authenticate to Google Cloud
        uses: google-github-actions/auth@9f7340860df7cdfaba9f643d21e26ff0024a5e77 # v3.1.0
        with:
          project_id: ${{ vars.GCP_PROJECT }}
          workload_identity_provider: ${{ vars.WIF_PROVIDER }}

      - name: Read the live IAM policy
        run: |
          gcloud projects get-iam-policy "$GCP_PROJECT" --format=json |
            jq -S '{bindings: [.bindings[] | {role, members: (.members | sort), condition: (.condition // null)}] | sort_by(.role)}' \
            > "$RUNNER_TEMP/observed.json"

      - name: Get a GitHub App token
        id: app
        uses: actions/create-github-app-token@acaece7d8da19e4b5d04e168913c70a76932682e # v3.5.0
        with:
          client-id: ${{ vars.APP_CLIENT_ID }}
          owner: ${{ github.repository_owner }}
          repositories: ${{ vars.BASELINE_REPO }}
          permission-contents: write
          permission-pull-requests: write

      - name: Open a PR if the policy drifted
        env:
          GH_TOKEN: ${{ steps.app.outputs.token }}
        run: |
          # fetch iam/<project>.json from the baseline repo, diff it against observed.json,
          # and if they differ: create a branch, PUT the new file, open a pull request
{% endhighlight %}

The last step is about 30 lines of `gh api` calls; the full version is in the [lab folder](https://github.com/vmsilvamolina/vmsilvamolina.github.io/tree/main/labs/github-apps-workload-federation-gcp). It writes the file through the contents API rather than `git push`, for a reason that shows up in the result.

Every value in that workflow is a repository **variable**, not a secret: the GCP project ID, the provider's resource name, the App's client ID, the baseline repo name. None of them is sensitive. The platform repository ended the lab with zero secrets.

The first run found no drift. Then I granted `roles/viewer` to a service account by hand, the way someone would during an incident, and ran it again:

{% highlight text %}
run 50881292707: DRIFT|reported|https://github.com/CloudPatrol/fed-lab-iam-baseline/pull/1
{"author":"fed-lab-drift-bot[bot]","number":1,"title":"IAM drift in fed-lab-05dff3","type":"Bot"}
{"author":"fed-lab-drift-bot[bot]","reason":"valid","verified":true}
secrets in CloudPatrol/fed-lab-platform: 0
{% endhighlight %}

<img src="/assets/images/postsImages/GH_Federation_04.webp" class="alignnone" alt="Pull request IAM drift in fed-lab-05dff3 opened by fed-lab-drift-bot[bot], with a diff adding roles/viewer for the drift-demo service account">

The commit shows `verified: true`. Commits created through the REST API by an App are signed by GitHub, so if the baseline repository requires signed commits, the bot passes without managing a signing key either.

## Testing what it refuses

A happy path proves the setup works. It doesn't prove the setup is narrow. To check that, I ran the same probe script (it requests an OIDC token, calls both sides and prints only HTTP codes and error messages) from workflows that should and shouldn't be trusted.

| Run | GitHub App | GCP STS | GCP `getIamPolicy` |
|---|---|---|---|
| `probes.yml` on `main` (control) | token issued | 200 | 403 |
| `untrusted.yml` on `main`, same code | `401 Federated credential authentication failed` | 200 | 403 |
| `probes.yml` on `feature/evil` | `401 Federated credential authentication failed` | `400 The given credential is rejected by the attribute condition.` | not reached |

Each row is a different layer saying no. A second workflow file in the *same* repository on the *same* branch can't use the App, because the policy names one file. On GCP it gets into the pool (right org, repo and branch) but has no role, because the binding only matches `iam-drift.yml`. A branch someone pushed without review is stopped by both sides before anything else happens.

The OIDC claims from those runs also confirmed two details. The token lives **300 seconds**. And the `sub` claim already uses the immutable format with numeric IDs, `repo:CloudPatrol@137724361/fed-lab-platform@1506089318:ref:refs/heads/main`, because the repository was created after GitHub's July 2026 change.

## The event filter is not optional

Branch protection makes people feel safe about "trust only `main`". The catch is that several events run on the default branch no matter who triggers them. GitHub's docs name `pull_request_target`, `issue_comment` and `workflow_run`. A policy that checks repository, workflow and branch, with **All events**, accepts all of them.

The `chatops` workflow starts on a comment that begins with `/drift`, the usual ChatOps pattern. With the policy on All events I commented on an issue, and the run's claims looked like this:

{% highlight text %}
"ref":"refs/heads/main","event_name":"issue_comment",
"workflow_ref":"CloudPatrol/fed-lab-platform/.github/workflows/chatops.yml@refs/heads/main"
RESULT|github-mint|201|{"contents":"write","issues":"write","metadata":"read","pull_requests":"write"}
{% endhighlight %}

An issue comment produced an installation token with every write permission the App has. In my private lab repo only members can comment. In a public repository, anyone with an account can.

Then I edited the policy to **Selected events** with only `workflow_dispatch`:

<img src="/assets/images/postsImages/GH_Federation_05.webp" class="alignnone" alt="Editing the chatops policy: the trigger events picker lists repository_dispatch, schedule, status, watch, workflow_call, workflow_dispatch and workflow_run, with only workflow_dispatch selected">

Same comment, same workflow, same branch:

{% highlight text %}
"event_name":"issue_comment"
RESULT|github-app|401|Federated credential authentication failed
{% endhighlight %}

A manual dispatch of the same workflow still got its token. The picker lists the Actions events, including `workflow_call`, `workflow_run` and `repository_dispatch`, and it has a **Select all** box at the top. I'd treat "All events" in a policy as a finding in review, the same way `pull_request_target` gets flagged.

## What the token can do, and how long it lasts

### Permissions come from the App, not from the workflow

The `permissions:` block in a workflow controls `GITHUB_TOKEN`. It has no effect on the installation token. Requesting a token without a body returned everything the App has. Requesting it with a body narrowed it:

{% highlight text %}
RESULT|github-mint|201|{"contents":"write","issues":"write","metadata":"read","pull_requests":"write"}
RESULT|github-mint-narrow|201|{"contents":"read","metadata":"read"}
{% endhighlight %}

That's what the `permission-*` inputs on `create-github-app-token` do, and it's why the drift workflow asks for exactly `contents: write` and `pull-requests: write`. But narrowing is something the *caller* chooses. The policy has no field for it.

### Audiences don't cross

The token the job requests for GCP and the one it requests for GitHub are both signed by the same issuer for the same job, so I checked that neither side accepts the other's:

{% highlight text %}
GCP-audience token sent to GitHub:
RESULT|github-app|401|Federated credential authentication failed
GitHub-audience token sent to GCP:
RESULT|gcp-sts|400|The audience in ID Token [https://github.com/login/oauth] does not match the expected audience.
{% endhighlight %}

That's the expected behavior, and it means a compromised GCP flow doesn't hand over the GitHub App, or the other way round.

### The OIDC token is a bearer token

This is the test from the opening. The `probes` workflow requested a GitHub-audience OIDC token, encrypted it with `openssl cms` to a certificate whose private key stayed on my laptop, and uploaded it as an artifact. The job ended. I downloaded the artifact, decrypted it and called the API:

{% highlight text %}
seconds left on the token: 287
GET /app -> 200 {"slug":"fed-lab-drift-bot","message":null}
NOTE REPLAY MINTS: installation token from the laptop
  {"permissions":{"contents":"write","issues":"write","metadata":"read","pull_requests":"write"},"expires_at":"2026-12-21T20:37:00Z"}
revoked: 204
{% endhighlight %}

GitHub didn't bind the token to the runner or to the job still being alive. That's how OIDC bearer tokens normally work (I only tested the GitHub side; I didn't replay a GCP-audience token). It changes how you should think about the five-minute lifetime, though. Five minutes is the window to *exchange* the token. What comes out is an installation token for an hour, with whatever permissions the thief asks for, up to everything the App has. The `permission-*` inputs in your workflow don't apply because the thief isn't using your step.

In a job with `id-token: write`, the runner exposes `ACTIONS_ID_TOKEN_REQUEST_URL` and `ACTIONS_ID_TOKEN_REQUEST_TOKEN` to the steps that run in it. My probe was a plain `curl` in a `run:` step. So "who can act as the App" is really:

- anyone who can change the trusted workflow file on the trusted branch,
- any action or script that runs in a job with `id-token: write` in that workflow,
- anything that can read the environment of those steps.

GitHub's docs say the first one directly: anyone who can edit a trusted workflow, or code that it runs, can act as the App. The second one is where most real pipelines are exposed, because a deploy job usually pulls in a handful of third-party actions.

## Retiring the private key

After the federated flow worked, I deleted my local copy of the `.pem` and ran the probes again. The installation token came back exactly as before, and nobody held the key anymore.

GitHub won't let you get rid of the last key entirely:

<img src="/assets/images/postsImages/GH_Federation_06.webp" class="alignnone" alt="Key pairs tab of the GitHub App: the only private key cannot be deleted, tooltip says You cannot delete the only private key. Generate a new key first.">

That's reasonable, since endpoints outside the five supported ones still need a JWT. In practice the private key is downloaded once when you generate it, so the honest version of "delete the key" is: make sure no copy exists anywhere. Delete the Actions secret, the file in Downloads, the one in the password manager someone "just in case" saved. If you have an old key that was ever stored in a secret, generate a new one, delete the old one in the App, and throw the new file away. The App keeps a key pair you can't use. I'd rather have that than a key in a secret store.

The earlier private-key step is a good argument for doing it. Before switching, I signed a JWT with the `.pem` on my laptop and got the same installation token, all write permissions, from a machine that had nothing to do with any pipeline. Federation doesn't make the App less powerful. It makes the App reachable from fewer places.

## What GCP's audit log shows

I enabled Data Access logs for STS and Resource Manager in Terraform. The calls from the pipeline are there, attributed to a federated principal:

{% highlight text %}
"method": "GetIamPolicy",
"subject": "principal://iam.googleapis.com/projects/291109057739/locations/global/workloadIdentityPools/github/subject/repo:CloudPatrol@137724361/fed-lab-platform@1506089318:ref:refs/heads/main",
"status": { "code": 7, "message": "An unexpected error occurred. Please try again later." }
{% endhighlight %}

Two things I didn't expect. The subject is the `sub` claim, which has the repository and branch but **not the workflow**. The allowed reads from `iam-drift.yml` and the denied ones from `probes.yml` and `untrusted.yml` carry the identical subject. You can tell them apart by the status, not by who made the call. If you need per-workflow attribution in GCP logs, you'd have to map `google.subject` to something that includes `workflow_ref` and stay under its 127-byte limit. I haven't tried that.

The second is that the denials are logged with status code 7 (`PERMISSION_DENIED`) and the message "An unexpected error occurred. Please try again later." If your detection searches the message text for "denied", it won't find these. Search on the code.

## What I'd do in a real organization

- **One App per job to be done.** The policy limits who can get a token, not what the token can do. The drift bot's App should have Contents and Pull requests on one repository and nothing else. A release bot is a different App.
- **Selected events, always.** For scheduled bots, `schedule` and `workflow_dispatch`. Never All events, and never `pull_request_target`, `issue_comment` or `workflow_run` on a workflow that holds `id-token: write`.
- **Keep the federated job small.** Only first-party or SHA-pinned actions in the job that has `id-token: write`. If you need to build, test or run third-party tools, do it in another job without that permission and pass artifacts across.
- **Protect the trusted branch and the workflow file.** Require reviews on `main` and add a CODEOWNERS entry for `.github/workflows/`. I couldn't test rulesets in this lab because the org is on the Free plan with private repositories, and that's a real gap: on that plan, the branch in your policy is protected only by convention.
- **Add an `environment` claim for anything sensitive.** With deployment protection rules, a human approves before the job runs, and the policy can require that the token came from that environment. That also needs a paid plan for private repositories.
- **Ask for permissions explicitly in every workflow.** The default is everything. `permission-*` inputs cost one line each.
- **Remove every copy of the private key** once the federated flow works, and confirm that the remaining App key pair has no copy anywhere.

## Wrapping up

The lab ended with a bot that reads IAM in GCP and opens signed pull requests in another repository, and the platform repository holds zero secrets. Each layer refused what it should. A different workflow file got `401` from GitHub and `403` from GCP. A different branch was stopped by both. An issue comment stopped working the moment the policy listed its events. The two limits to plan around are the ones that surprised me. A five-minute OIDC token can be carried off the runner and turned into a one-hour installation token with every permission of the App. And GCP's audit log can't tell you which workflow made the call. Scripts, Terraform, workflows and the full run log are in the [lab folder](https://github.com/vmsilvamolina/vmsilvamolina.github.io/tree/main/labs/github-apps-workload-federation-gcp).

If you're on Azure, the same keyless pattern for the cloud half is in [Azure Workload Identity Federation with GitHub Actions](/azure-workload-identity-federation-github-actions/).

Happy scripting!
