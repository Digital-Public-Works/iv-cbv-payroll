# Infrastructure Drift Response Runbook

This document explains to do when the infrastructure drift check fails.

The infrastructure drift check compares what's in Terraform in Git to what is running at AWS. If there are any differences, the check fails. The goal of the check is to ensure that Terraform accurately reflects what we are running.

A failed scheduled run (or a manual run with **report_issue** checked) opens one issue, **"Infrastructure
drift check failing"**. Later failures add a "Still failing" comment to the same issue. The next scheduled or report_issue run that passes on every job closes it.

Every difference between Terraform and what's deployed must be either changed in Terraform or changed in AWS so that the two match.

**Who:** any engineer can triage. Applying or reverting needs AWS admin access, except for service-layer
changes that go out with a release deploy.

## What is monitored

**Terraform layers.** The [Check infra deploy status](../../../.github/workflows/check-infra-deploy-status.yml)
workflow runs `terraform plan -detailed-exitcode` daily for every layer and environment below, using the
code on `main`. Each check succeeds only if what is deployed to AWS matches the code.

| Layer                        | Environments                | Normally applied by                            |
| ---------------------------- | --------------------------- | ---------------------------------------------- |
| `infra/accounts`             | prod and demo AWS accounts  | AWS admin                                      |
| `infra/networks`             | prod, demo                  | AWS admin                                      |
| `infra/app/database`         | prod, demo, a11y            | AWS admin                                      |
| `infra/app/service`          | prod, demo, a11y            | CI, on each release deploy (or an AWS admin)   |
| `infra/app/build-repository` | shared                      | AWS admin                                      |
| `infra/app/static-assets`    | shared                      | AWS admin                                      |

This does not check: the log-archive account (`infra/log-archive`, `infra/app/security-scan-reports`), and settings
that aren't managed in Terraform, such as IAM Identity Center configuration.

**Container images.** ECR repositories use immutable tags that are scanned on each push. Each image is tagged with the
git commit it was built from, so a running task's image tag identifies the exact code. A task definition or ECS service changed outside Terraform shows up in the
`infra/app/service` plan.

## When an `infra-drift` issue appears

1. **Open the failed run** from the issue. For each failed job, expand **Check Terraform plan**.
2. **Read the plan.** Note each resource and attribute that would change. If the job ended in `Error:`
   instead of a plan, the check itself is broken (credentials, provider, state). That's not drift, but it needs to be fixed.
3. **Find the cause.** Look at recently merged PRs that touch `infra/`, and at recent applies. For a change
   made directly in AWS, use CloudTrail **Event history** in that account (it covers the last 90 days) to
   see who made it and when.
4. **Decide whether it was approved.** A change is approved if it came from a merged PR or an approved
   apply. Then:

| What you found                                                                                                  | Approved? | Action                                                                                                                       |
| ---------------------------------------------------------------------------------------------------------------- | --------- | ---------------------------------------------------------------------------------------------------------------------------- |
| In code on `main` but not applied yet (a merged PR waiting for an admin apply or the next release)               | Yes       | Apply it ([below](#applying-or-reverting)), or let the next release deploy apply the service layer.                          |
| In AWS but not in code (an approved console fix, or a change AWS makes itself, such as an RDS minor version upgrade) | Yes       | Bring it into Terraform with a PR. If AWS manages the value, use `lifecycle { ignore_changes }` with a comment saying why. |
| Neither                                                                                                          | **No**    | Undo it with a Terraform apply, and **tell the security lead the same day**, with a link to the issue.                       |

5. **Record it** on the issue, using the [template below](#issue-comment-template). Don't close the issue by hand.
   [Run the check again](#confirm-the-fix) and let the workflow close it when the checks pass.

## Applying or reverting

Run from an up-to-date `main`, signed in to the right AWS account. **Read the plan before typing `yes`.**
It should show only the change you expect. If it shows anything else, type `no` and ask.

| Layer            | Command                                                         |
| ---------------- | --------------------------------------------------------------- |
| accounts         | `make infra-update-current-account`                             |
| networks         | `make infra-update-network NETWORK_NAME=<env>`                  |
| database         | `make infra-update-app-database APP_NAME=app ENVIRONMENT=<env>` |
| service          | `make infra-update-app-service APP_NAME=app ENVIRONMENT=<env>`  |
| build-repository | `make infra-update-app-build-repository APP_NAME=app`           |
| static-assets    | `make infra-update-app-static-assets APP_NAME=app`              |

- **Database:** if the plan changed the role-manager Lambda, run
  `make infra-check-app-database-roles APP_NAME=app ENVIRONMENT=<env>` afterwards.
- **Service in demo or prod:** release deploys apply this layer from `release-demo` or `release-prod`. If
  `main` has infra changes that aren't released yet, a manual apply from `main` ships them too, and the plan
  will show them. In that case, apply from the release branch instead, or wait for the release.

### Confirm the fix

Actions → **Check infra deploy status** → **Run workflow** on `main`, with **report_issue** ticked. When every
job passes, the workflow closes the issue.

## Issue comment template

```
**What changed:** <layer> / <environment>: <resource>, <attribute> (<old> → <new>)
**Cause:** <PR link / apply / CloudTrail: who and when>
**Approved:** yes (<PR or approval link>) / no
**Action:** <applied / PR #... / reverted with `make ...` at HH:MM UTC, commit <sha>>
<plan excerpt and the "Apply complete" line>
**Security lead told:** <yes, when> / not needed (approved)
```

## Testing the loop

To test detection and response end to end, make a harmless change in demo (for example, add a tag to the
demo load balancer). Then run the check with **report_issue** ticked and follow this runbook to revert it.
Don't promote to `release-demo` while the test change is in place: the demo deploy applies the service
layer and would undo the change before the check sees it.
