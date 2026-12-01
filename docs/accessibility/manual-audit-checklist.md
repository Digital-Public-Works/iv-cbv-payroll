# Manual Accessibility Audit Checklist

Automated axe checks run on every pull request (see
[Automated accessibility checks](../../README.md#automated-accessibility-checks)), but they can't confirm
contextual issues like accurate labels, keyboard behavior, focus management, or screen reader announcements. This
audit covers those gaps across the major user paths.

- **Cadence:** every 6 months
- **Owner:** Kali, through March 2027. A platform team owner will be named after that.
- **Performed by:** [TODO: internal owner or external vendor]
- **Last completed:** [date]
- **Next due:** [date]

## Test plan

Test environments, links, Argyle sandbox credentials, user scenarios, and the page dictionary live in the
[Verify My Income A11y Audit Manual](TODO_CHECK_IF_WE_WANT_THIS_LINK_AVAILABLE_IN_EXTERNAL_DOCUMENTATION). It is kept outside the repo because it contains
environment links and test credentials.

In non-production environments, the `/cbv/preview` routes render individual pages without walking the full flow.
Use them to re-check a single page.

## How to run it

For each scenario in the audit manual, run the
[QA / Manual Testing checklist](./best-practices-by-role.md#qa--manual-testing) (automated checker, color contrast,
accessibility tree, keyboard-only, screen reader, element list) in English and Spanish, and also check:

- [ ] Zoom to 200%: no lost content or functionality
- [ ] Reflow at 400% (320px): no horizontal scrolling
- [ ] Focus moves to a sensible place after each page load, modal open/close, and error
- [ ] Argyle connection modal: focus moves into the modal and returns on close
- [ ] Help modal: focus is trapped, Escape/close works, and focus returns
- [ ] Form validation errors on each form page are announced and tied to the field via `aria-describedby`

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
