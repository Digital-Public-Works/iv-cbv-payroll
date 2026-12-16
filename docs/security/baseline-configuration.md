# Verify My Income (VMI) Baseline Configuration

Version: 1.0 (draft) · Baseline as of: 2026-12-16 · Owner: Security lead

This document records the baseline configuration of VMI's production system and how the baseline is reviewed and updated. It covers GovRAMP control CM-02. Part A is the baseline. Part B is the review procedure. Part C is the review log.

---

## Part A: Baseline configuration

### A1. Scope

The baseline covers VMI production: AWS account 850027065051 (prod), region us-east-1. It includes the VMI application and the VMI Admin Portal (vmi-admin), which runs in the same account.

Outside the baseline:

- **Demo and accessibility-testing environments** (AWS account 929368846564). They are outside the authorization boundary. The daily drift check still compares them with Terraform.
- **Log-archive account** (899776212152). It holds archived logs and scan reports and is managed by its own Terraform (`infra/log-archive`).
- **Partner configuration.** Each partner's configuration (branding, wording, payroll providers, delivery methods, report options, API tokens) is application data stored in the production database and changed through the Admin Portal (see the Admin API row in A2). It is not part of the baseline.

VMI lets people applying for public benefits verify their income by consenting to a read-only retrieval of their payroll data through third-party payroll data providers including Argyle and Pinwheel. VMI turns that data into an income report and delivers it to the partner agency. It runs as a multi-tenant software-as-a-service application in AWS us-east-1.

### A2. Components and versions

These tables are a snapshot taken at the review date in Part C. The current versions are always the ones in the source files listed in A4.

**Software**

| Component | Version | Defined in |
|---|---|---|
| Ruby | 3.4.13 | `app/.ruby-version`, `app/Dockerfile` (`ARG RUBY_VERSION`) |
| Container base image | Official Docker Hub `ruby:3.4.13` image | `app/Dockerfile` |
| Ruby on Rails | 8.1.4.1 | `app/Gemfile.lock` |
| wkhtmltopdf (PDF reports) | 0.12.6 (wkhtmltopdf-binary 0.12.6.10) | `app/Gemfile.lock` |
| Node.js (front-end build only; removed from the release image) | 24.19.0 | `app/.node-version` |
| PostgreSQL (Aurora) | 14.22 | `infra/modules/database` (minor version is AWS-managed, see A5) |
| Terraform | 1.8.3 | `.terraform-version` |

All other Ruby and JavaScript libraries are pinned to exact versions in `app/Gemfile.lock` and `app/package-lock.json`, which are part of the baseline (A4).

**AWS services and resources (prod)**

| Area | What runs | Key settings |
|---|---|---|
| Web application | ECS Fargate cluster `app-prod`, service `app-prod` (Puma) | 1 vCPU and 4 GB per task; autoscales from 1 to 3 tasks |
| Background workers | ECS service `app-prod-worker` (Shoryuken) | Autoscales from 2 to 6 tasks on queue backlog and CPU |
| Scheduled jobs | EventBridge Scheduler starts Step Functions, which run ECS tasks | `infra/modules/service/scheduled_jobs.tf` |
| Admin Portal | ECS Fargate cluster and service `vmi-admin` | Staff sign in with Google Workspace |
| Admin API | Private API Gateway `app-prod-admin-api`, reached through an execute-api VPC endpoint, forwarding through a VPC link to the internal load balancer `app-prod-admin-api` | Callable only by the Admin Portal; in prod, partner settings change only by promotion from demo |
| Database | Aurora PostgreSQL Serverless v2 cluster `app-prod` | 1 to 5 capacity units; storage encrypted; 7-day backup retention plus AWS Backup |
| Database roles | Lambda `app-prod-role-manager` (Python 3.9) | Creates and checks the app and migrator database roles |
| Queues | SQS `report_sender`, `mixpanel_events`, `newrelic_events`, `dead_letter_queue` | |
| Email | SES domain identity `verifymyincome.org` | |
| Files | S3 `dpw-iv-cbv-payroll-app-prod` (application files), `app-prod-access-logs…` (load balancer logs) | |
| Static assets | CloudFront `static.verifymyincome.org` from S3 `dpw-iv-cbv-payroll-static-assets` | |
| Public entry point | Internet-facing load balancer `app-prod` | HTTPS, ACM certificate for `verifymyincome.org` and `*.verifymyincome.org` |
| Container images | ECR `iv-cbv-payroll-app` and `vmi-admin` | Image tags immutable |
| Secrets and keys | SSM Parameter Store (`/service/app-prod/…`), Secrets Manager (`vmi-admin/…`), KMS | |
| Monitoring | CloudWatch logs and alarms, SNS, New Relic (application monitoring, metric streams, SES events), Amazon Inspector | |
| Terraform state | S3 `iv-cbv-payroll-850027065051-us-east-1-tf` (with access-log bucket) | |

VMI runs no virtual machines. A review on 2026-12-15 found no EC2 instances in any region of the production account.

### A3. Network and external connections

**Network** (`infra/networks`, `infra/project-config/networks.tf`, `infra/modules/network`)

| Item | Setting |
|---|---|
| VPC `prod` | 10.0.0.0/20 across three availability zones (us-east-1a, 1b, 1c) |
| Public subnets | 10.0.10.0/24, 10.0.11.0/24, 10.0.12.0/24: load balancer and NAT gateway |
| Private subnets | 10.0.0.0/24, 10.0.1.0/24, 10.0.2.0/24: ECS tasks |
| Database subnets | 10.0.5.0/24, 10.0.6.0/24, 10.0.7.0/24: Aurora |
| Outbound internet | One NAT gateway |
| VPC endpoints | S3 (gateway), execute-api (interface, for the Admin API) |
| DNS | Route 53 zone `verifymyincome.org` (records in Terraform; see A5 for the zone itself) |

**External connections**

| Party | Direction | Purpose |
|---|---|---|
| Applicants' browsers | Inbound HTTPS | The applicant-facing web application |
| Partner case-management systems | Inbound HTTPS API | Create invitations with a partner API token |
| Argyle | Outbound API; inbound webhooks; Argyle Link in the applicant's browser | Payroll data retrieval |
| Pinwheel | Outbound API; inbound webhooks; Pinwheel Link in the applicant's browser | Payroll data retrieval |
| Partner systems | Outbound | Report delivery through one or more of the channels below, as set in each partner's configuration |
| New Relic | Outbound | Application monitoring, metric streams, SES event forwarding |
| Mixpanel | Outbound | Product analytics |
| Slack (the team's internal workspace) | Outbound email through SES | Platform reports to an internal channel |
| Google Workspace | Outbound (Admin Portal) | Staff sign-in to the Admin Portal |
| GitHub Actions | Inbound to AWS through OIDC roles | Build, deploy and the daily drift check |
| Docker Hub | Build time only | Ruby base image |

**Partner delivery channels** (`app/app/services/transmitters/`)

| Channel | What is sent | Protection |
|---|---|---|
| SFTP | Report PDF, plus a paystubs PDF if enabled, uploaded to the partner's SFTP server | SSH-encrypted transfer |
| S3 | Report PDF and CSV, plus paystubs if enabled, as one `.tar.gz` in a partner S3 bucket | GPG-encrypted with the partner's public key when the partner provides one |
| JSON API | Report data, optionally with the report PDF, posted to the partner's HTTPS endpoint | HTTPS; payload signed with an HMAC (`X-IVAAS-Signature`) |
| Webhook | Report-submission and transmission-complete events posted to the partner's HTTPS endpoint | HTTPS; payload signed with an HMAC (`X-VMI-Signature`) |
| Email | Report PDF attached to an email sent through SES to a partner mailbox | SES requires TLS to the receiving mail server (`require-tls` configuration set, the domain's default) |

Partners can also receive a weekly summary email (SES) and a daily CSV summary of submitted cases over their SFTP channel.

### A4. Where the baseline is defined

The baseline is the configuration in these version-controlled sources. Production runs what is on the `release-prod` branch.

| Source | Repository | What it defines |
|---|---|---|
| `infra/accounts` | iv-cbv-payroll | Account-level setup, including the GitHub Actions roles and their permissions |
| `infra/networks` | iv-cbv-payroll | VPC, subnets, NAT, endpoints, DNS records, certificates |
| `infra/app/app-config/prod.tf` | iv-cbv-payroll | Production settings: sizes, scaling limits, domains, backups |
| `infra/app/database` | iv-cbv-payroll | Aurora cluster, backups, role-manager Lambda |
| `infra/app/service` | iv-cbv-payroll | ECS services, load balancers, queues, email, storage, scheduled jobs, Admin API, monitoring |
| `infra/app/build-repository` | iv-cbv-payroll | ECR repository for application images |
| `infra/app/static-assets` | iv-cbv-payroll | CloudFront and the static-assets bucket |
| `infra/modules/*` | iv-cbv-payroll | Shared Terraform modules used by the layers above |
| `app/Dockerfile`, `app/.ruby-version`, `app/Gemfile.lock`, `app/package-lock.json`, `app/.node-version` | iv-cbv-payroll | Application image, runtime and dependency versions |
| `.terraform-version` | iv-cbv-payroll | Terraform version |
| `infra/identity`, `infra/service` | vmi-admin | Admin Portal roles, ECS service and supporting resources |

Changes to these sources are made by pull request. GitHub Actions deploys the application layer from the release branches. Admins apply the accounts, networks and database layers from code merged to `main`. A daily drift check compares every layer with Terraform and opens a GitHub issue on any difference (control CM-02(02)).

### A5. Known exceptions

These production items are not created by the Terraform in A4. Each is listed here so the baseline is complete.

| Item | How it is managed |
|---|---|
| New Relic Metric Streams: 6 CloudFormation stacks named `NewRelic-Metric-Streams-Prod…`, created 2025-09-26. They include two Lambda functions, the S3 bucket `firehose-backup-c4900aa0` and an IAM role that New Relic uses to read metrics | Installed from New Relic's CloudFormation template; changed only through those stacks |
| Amazon Inspector, scanning EC2, ECR and Lambda | Enabled in the AWS console |
| S3 bucket `dpw-iv-cbv-payroll-prod-athena-queries`, created 2025-10-20 | Created by hand to hold Athena query results |
| An SES email identity for an internal Slack channel's email address | Verified by hand; used to send platform reports to the team's internal Slack |
| Secret values in SSM Parameter Store (`/service/app-prod/…`) and Secrets Manager (`vmi-admin/…`) | Values are set by admins. Terraform defines or reads the names but does not hold the values |
| Route 53 hosted zone `verifymyincome.org` | The zone exists outside Terraform (`manage_dns = false`). Terraform manages the records in it |
| IAM Identity Center permission sets (people's access to AWS) | Managed in the AWS organization's management account |

Settings that AWS or autoscaling changes on its own, and that Terraform deliberately ignores:

- **Aurora PostgreSQL minor version.** AWS applies minor upgrades automatically. Each review records the actual version.
- **ECS task counts.** Autoscaling sets them within the limits in A2.
- **Target-tracking alarms and the Step Functions events rule.** AWS creates these from the autoscaling policies and the scheduled-jobs state machine, which are in Terraform.

### A6. Security settings

Security-relevant settings (encryption, network rules, IAM policies, TLS, logging and retention) are defined in the Terraform listed in A4. Checkov scans that Terraform on every pull request and every push to `main`. A separate configuration-settings standard will be added under control CM-06.

---

## Part B: Review and update procedure

### B1. When the baseline is reviewed

The Security lead reviews the baseline and updates this document:

1. **At least once a year**, in December.
2. **When a significant change occurs.** A significant change is one "likely to substantively affect the security or privacy posture of a system" (NIST SP 800-37 Rev. 2, Appendix F). For VMI that includes:
   - adding or removing an AWS service or a system component;
   - a new external connection;
   - adding a payroll-data provider or partner delivery channel to the ones VMI supports;
   - changes to IAM permissions, network rules or encryption;
   - processing a new type of personal information;
   - a major version upgrade of Ruby, Rails, PostgreSQL or Terraform;
   - adding any AI or machine-learning feature;
   - a new law, regulation or partner requirement that changes how VMI must operate.
3. **When directed** by the SAC or the GovRAMP PMO, within the time they set.
4. **When components are installed or upgraded** (see B2).

For a significant change, the review is done in the change's pull request or within 30 days after the change reaches production.

### B2. Installs and upgrades

Every install or upgrade is a pull request that changes a source in A4: a Terraform file, the Dockerfile, a lockfile or a version file. Because those sources are the baseline, the pull request updates the baseline in the same change.

If the change adds or removes a component, or is a major version upgrade, the same pull request (or a follow-up within 30 days) also updates Part A of this document and adds an entry to the review log.

### B3. What a review covers

1. Compare Part A with the sources in A4 and with production, and update anything that has changed.
2. Record the actual Aurora PostgreSQL version.
3. Confirm that the latest drift check passed for every production layer, or record the open differences.
4. Look for production resources that are not in Terraform. Remove them, or add them to A5.
5. Confirm that the scope in A1 is still correct.

### B4. Records and approval

Each review is recorded in Part C. An entry gives the date, what triggered the review, what was checked, what changed and who reviewed it. An Admin, as defined in the VMI Change Access Policy, approves each review by approving the pull request that records it. Part C lists that pull request; GitHub records who approved it and when.

---

## Part C: Review log

| # | Date | Trigger | Result | Reviewer | Approval |
|---|---|---|---|---|---|
| 1 | 2026-12-16 | Significant change (12/3 production release) and component upgrades; first review | Baseline established (version 1.0); one unmanaged resource removed | Runako Godfrey, Security lead | PR #____ |

**Entry 1: 2026-12-16**

*Trigger.* The 2026-12-03 production release (#851). It is a significant change under B1 because it widened the GitHub Actions deploy role's IAM permissions to add ECS autoscaling. It also included dependency upgrades for security advisories (#819). As the first review, this entry also establishes the baseline in Part A.

*What was checked* (B3):

1. Part A matches the sources in A4 and production. The running image is built from the head of `release-prod` (#851), and its versions match A2.
2. Aurora PostgreSQL: 14.22.
3. Drift check: passed for every layer on 2026-12-16.
4. Resources outside Terraform: only the items in A5, plus resources AWS creates from Terraform settings. One stopped EC2 instance launched in 2025 was not in Terraform; it was terminated on 2026-12-15.
5. Scope (A1): confirmed.

*Changes.* Part A written as version 1.0 of this document.

---

Each version of this document is approved by an Admin's review of the pull request listed in Part C.
