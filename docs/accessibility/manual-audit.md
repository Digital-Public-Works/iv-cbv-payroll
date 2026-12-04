# Manual Accessibility Audit Checklist

Automated axe checks run on every pull request (see [Automated accessibility checks](../../README.md#automated-accessibility-checks)), but they can't confirm contextual issues like accurate labels, keyboard behavior, focus management, or screen reader announcements. Regularly scheduled audits will help to cover these gaps across the major user paths.

- **Cadence:** every 6 months
- **Owner:** Kali, through March 2027. A platform team owner will be named after that.
- **Performed by:** [TODO: internal owner or external vendor]
- **Last completed:** [date]
- **Next due:** [date]

## Test plan

Test environments, links, Argyle sandbox credentials, user scenarios, and the page dictionary live in the Verify My Income A11y Audit Manual on DPW's google drive. 

In non-production environments, the `/cbv/preview` routes render individual pages without walking the full flow.
Use them to re-check a single page.

### Not covered by the audit manual

- [ ] Caseworker portal: sign-in and entry pages (`/:client_agency_id`)

## Review accepted risks

- [ ] List every axe rule skip: `grep -rn "skip_axe_rules:" app/spec/e2e`
- [ ] Confirm each skip still follows the
      [Skipping an accessibility rule](../../CONTRIBUTING.md#skipping-an-accessibility-rule) policy, and remove any
      whose tracking ticket is closed.
- [ ] Confirm every page added since the last audit is visited through `verify_page` in an E2E spec.

## After the audit

- [ ] Log each finding as a ticket tagged "a11y" (see "Logging issues" in the audit manual)
- [ ] Update **Last completed** and **Next due** above
