# What are you changing?

**Start with your ticket.** Answer every question below. A change can have more than one "yes."

| # | Does the change... | If yes, go to |
|---|---|---|
| 1 | Ask people to type, choose, or upload something, or show an error about their answer? | [**Forms and errors**](#forms-and-errors) |
| 2 | Add or change something people click to do an action or go somewhere? | **Buttons and links** |
| 3 | Add or change a picture, logo, chart, or icon? | **Images and icons** |
| 4 | Open a window on top of the page? | **Modals** |
| 5 | Change part of the page without loading a new page? | **Dynamic updates** |
| 6 | Use a control that plain HTML or USWDS doesn't provide, a complex one (like a search with suggestions), or one from an outside company (like Argyle)? | **Custom components** |

**Then, for every change:** check the general rules in Best Practices by Role.

**All "no"?** You only need the general rules. Changes to text, color, or layout usually land here.

**Not sure?** Choose "yes." Reading an extra section is better than missing one.

## Examples

| The ticket says... | Sections to read |
|---|---|
| "Add a required phone number field" | Forms and errors |
| "Add a trash can icon that deletes a file" | Buttons and links, Images and icons |
| "Ask 'Are you sure?' in a pop-up" | Modals, Buttons and links |
| "Update search results while people type" | Forms and errors, Dynamic updates |
| "Build a new on/off switch" | Custom components, Forms and errors |
| "Change the color of a heading" | General rules only |

## Forms and errors

### Start with

Use standard HTML fields with USWDS styles.

**Note:** `UswdsFormBuilder` is not our current standard. It was built during an earlier iteration of this application and while it is still used, it has known issues around error handling. Don't copy its patterns without checking them against this guide.

### Choose an input

| If people need to... | Use | Remember |
|---|---|---|
| Type a short answer | Text input | Use the right type, such as `email` or `tel` |
| Type a long answer | Text area | Explain any character limit |
| Pick one from a few choices | Radio buttons | Give the group a label |
| Pick any number of choices | Checkboxes | Give the group a label |
| Pick one from a long list | Select | Don't change the page when they choose |
| Enter a date they know | Month, day, and year fields | Give the group a label and show the format |
| Upload a file | File input | Say which file types and sizes are allowed |

**Anything else**, such as a slider, switch, or search with suggestions, goes to Custom components.

### Answer these in the ticket

1. What is the visible label for each field?
2. Which fields are required? How will people know?
3. Is a format needed, such as MM/DD/YYYY?
4. What can go wrong, and what will each error message say?
5. Does the field ask for the user's own information, such as their name or phone number?
6. Will people submit legal, financial, or personal data? If so, how can they check or undo it?

### Copy these into the ticket

Delete any that don't apply.

- [ ] Every field has a visible label that says what to enter. *(WCAG 1.3.1 A, 2.4.6 AA, 3.3.2 A)*
- [ ] Screen readers read the label and any hint with the field. *(1.3.1 A, 4.1.2 A)*
- [ ] Related choices, such as radio buttons, share a group label. *(1.3.1 A)*
- [ ] Required fields and formats are explained before people submit. *(3.3.2 A)*
- [ ] Each error names the field and says what is wrong. *(3.3.1 A)*
- [ ] Each error says how to fix it, if we know how. *(3.3.3 AA)*
- [ ] Errors are shown in text, not just by color. *(1.4.1 A, 3.3.1 A)*
- [ ] After a failed submit, focus moves to the first field with an error. Screen readers read the error with that field. *(our pattern, supports 3.3.1 A)*
- [ ] People can see each input's edges and selected state. The contrast is at least 3:1. *(1.4.11 AA)*
- [ ] People can use every field and submit with only a keyboard. *(2.1.1 A)*
- [ ] Choosing an answer doesn't unexpectedly submit the form or change the page. *(3.2.2 A)*
- [ ] Fields about the user have the right `autocomplete` value. *(1.3.5 AA)*
- [ ] People can undo, check, or confirm legal, financial, or personal data. *(3.3.4 AA)*

### For developers

- Give each error message an `id`.
- On the field, set `aria-describedby` to that `id` and `aria-invalid="true"`. Keep any hint's `id` in the list.
- Remove both error settings when the error is fixed. Keep the hint's `id`.
- Don't put inline errors in an alert or live region. Screen readers may read them twice.
- Put all text in translation files.

**Example of a field with an error:**

```html
<label class="usa-label" for="phone">Phone number (required)</label>
<div class="usa-hint" id="phone-hint">Enter 10 digits</div>
<span class="usa-error-message" id="phone-error">Phone number must have 10 digits</span>
<input class="usa-input usa-input--error" id="phone" name="phone" type="tel"
       autocomplete="tel-national" required
       aria-invalid="true" aria-describedby="phone-error phone-hint">
```

The text is in English here to keep the example short. Real text goes in translation files.

**Exception:** the comment box on the payment details page uses a live region. It has a character count, so screen reader users need to hear when they reach the limit. Don't copy this for other errors.

### How to check

1. Put away your mouse. Fill out and submit the form with a keyboard.
2. Submit it with mistakes. Check where focus goes.
3. Repeat with VoiceOver. Listen for the label, hint, and error.
4. Check that errors still make sense without color.

### Learn more

- [USWDS: Form](https://designsystem.digital.gov/components/form/)
- [MagentaA11y: hint, help, or error](https://www.magentaa11y.com/web-criteria/component/help-hint-error) *(skip its `role="alert"` example)*
- [A11y Project checklist](https://www.a11yproject.com/checklist/)
