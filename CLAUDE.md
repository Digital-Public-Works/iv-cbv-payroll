# CLAUDE.md - Project Guide for Claude Code

## Project Overview
Consent-Based Verification (CBV) Payroll, a.k.a. **Verify My Income (VMI)** — an income verification system that lets benefit applicants verify income by retrieving payroll data directly from payroll providers with the applicant's consent. **Argyle is the active provider; a Pinwheel integration exists in code but is NOT active in production.** Multi-tenant architecture supporting multiple **partners** (state agencies and non-state partners). Note: the system uses **no AI/ML** — it surfaces authoritative payroll data, and eligibility workers make benefit determinations.

## Tech Stack
- **Backend:** Ruby on Rails 8.1, Ruby 3.4 (see `app/.ruby-version`)
- **Frontend:** Hotwire (Turbo + Stimulus), USWDS (U.S. Web Design System)
- **Database:** PostgreSQL 14
- **Background jobs:** AWS SQS via Shoryuken (`config.active_job.queue_adapter = :shoryuken`)
- **Cache:** Rails in-process `:memory_store`. *(Redis is aspirational — NOT currently used; there is no Redis gem or running Redis.)*
- **Infra:** Terraform (in `/infra`), Docker, AWS (RDS, SES, S3, SQS)
- **JS Tests:** Vitest
- **Ruby Tests:** RSpec with Capybara, Selenium, VCR, Factory Bot

## Directory Structure
**The Rails root is `app/`, not the repo root.** In the tree below, indented entries live inside `app/`. Elsewhere in this file, Rails paths like `app/services/` or `bin/...` are relative to the Rails root (so `app/services/` is `app/app/services/` from the repo root).
```
app/                - Rails application root (Gemfile, Makefile, docker-compose.yml)
  app/              - models, controllers, views, services, components, jobs
  config/           - Rails configuration
  db/               - Migrations and schema
  lib/              - incl. client_agency_config.rb and rake tasks (lib/tasks/)
  spec/             - RSpec + Vitest tests
  analytics/        - Python Jupyter notebooks
infra/              - Terraform infrastructure code
docs/               - Documentation (also app/docs/)
load_testing/       - Load testing setup
api-docs/           - API documentation
.github/workflows/  - CI/CD workflows
```

## Common Commands
Run these from `app/` (e.g. `cd app` first). `app/Makefile` also wraps many of them: `make test`, `make lint`, `make lint-ci`, `make start-container`, `make db-reset`, `make rails-console`.
```bash
# Run all Ruby tests
bundle exec rspec

# Run a specific test file
bundle exec rspec spec/path/to/file_spec.rb

# Run JS tests
npx vitest run

# Start dev server (via Docker)
docker compose up

# Linting
bundle exec rubocop
bundle exec erb_lint --lint-all
npx prettier --check .

# Database
bin/rails db:migrate
bin/rails db:seed
```

## Testing Conventions
- Tests live in `spec/` mirroring `app/` structure
- Use Factory Bot for test data (factories in `spec/factories/`)
- VCR cassettes for external API calls
- Feature tests use Capybara + Selenium

## Code Style & Linting
- RuboCop with `rubocop-rails-omakase` and `rubocop-rspec`
- ERB Lint for templates
- Prettier for JavaScript (100 char width, 2-space indent)
- Pre-commit hooks configured in `.pre-commit-config.yaml` (repo root; hooks run linters with `--cd app`)
- Follow existing Rails conventions in the codebase

## Key Patterns
- Multi-tenant: partner configs are **database-canonical** (`PartnerConfig`, loaded lazily per request by `ClientAgencyConfig` into a per-process in-memory cache with a 10-minute TTL, so changes take effect without a restart — no runtime YAML; the `partner_config` rake task imports/exports YAML). Partner settings and API tokens are managed through the separate Admin Portal app (via the admin API). Partners include PA DHS, AZ DES (live) and sandbox. (LA LDH was a pilot partner and has been removed.) Current term is "partner"; the legacy tenant column is still `client_agency_id`.
- i18n: all user-facing strings should use translation keys
- Service objects in `app/services/`
- ViewComponents in `app/components/`
- PDF generation (wkhtmltopdf) for income reports
- Aggregator integrations: **Argyle** (active). Pinwheel adapters exist in code but are **not in production use** — deprioritize Pinwheel-only concerns; re-enabling would require a full re-evaluation.
- Admin Portal integration: the admin API code lives in `app/services/admin_api/` (config, partner writes, API tokens, request signing, connectivity check). The Admin Portal itself is a separate repo.
- `bin/solidqueue-health-check.sh` is a leftover; Solid Queue is not in use (jobs run on Shoryuken/SQS).

## CI/CD (GitHub Actions)
There are ~34 workflows in `.github/workflows/` (deploys, PR environments, Terraform plans, vulnerability/OWASP scans, a11y, etc.). The main checks on PRs:
- `rspec.yml` — Ruby tests
- `rspec-integration.yml` — Ruby integration tests
- `e2e-tests.yml` — End-to-end tests
- `js-vitest.yml` — JavaScript tests
- `rubocop.yml` — Ruby linting
- `erblint.yml` — ERB linting
- `brakeman-analysis.yml` — Security scanning
- `i18n-health.yml` — Translation key validation
