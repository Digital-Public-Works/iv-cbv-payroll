# What are you changing?

**Start with your ticket.** Answer every question below. A change can have more than one "yes."

| # | Does the change... | If yes, go to |
|---|---|---|
| 1 | Ask people to type, choose, or select something? Could their answer result in an an error being shown? | [**Forms and errors**](#forms-and-errors) |
| 2 | Require people to click to do an action or go somewhere? | [**Buttons and links**](#buttons-and-links) |
| 3 | Add or change a picture, logo, chart, or icon? | **Images and icons** |
| 4 | Open a window on top of the page? | **Modals** |
| 5 | Change part of the page without loading a new page? | **Dynamic updates** |
| 6 | Use a control that plain HTML or USWDS doesn't provide, or one from an outside company (like Argyle)? | **Custom components** |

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

#### Simple inputs

| If people need to... | Use | Remember |
|---|---|---|
| Type a short answer | [Text input](https://designsystem.digital.gov/components/text-input/) | Use the right type, such as `email` or `tel` |
| Type a long answer | [Text area](https://designsystem.digital.gov/components/text-input/) | Explain any character limit |
| Pick one from a few choices | [Radio buttons](https://designsystem.digital.gov/components/radio-buttons/) | Give the group a label |
| Pick multiple choices | [Checkboxes](https://designsystem.digital.gov/components/checkbox/) | Give the group a label |
| Pick one from a long list | [Select](https://designsystem.digital.gov/components/select/) | Don't change the page when they choose |
| Enter a date they know | [Month, day, and year fields](https://designsystem.digital.gov/components/memorable-date/) | Give the group a label and show the format |
| Search with a button | [Search](https://designsystem.digital.gov/components/search/) | Label the search box, and include the word "Search" in the button, even if it only shows an icon |

#### Complex inputs

These need extra testing with a keyboard and a screen reader.

| If people need to... | Use | Also check |
|---|---|---|
| Search a long list | [Combo box or autocomplete](https://designsystem.digital.gov/components/combo-box/) | Arrow keys move through the choices. USWDS says to consider a Select instead because of known issues with assistive technology |
| Pick a date from a calendar | [Date picker](https://designsystem.digital.gov/components/date-picker/) | People can also type the date, and the format is shown. USWDS found that people had trouble typing dates, so test this |
| Pick a start and end date | [Date range picker](https://designsystem.digital.gov/components/date-range-picker/) | Each date has a clear label, and people can also type it. USWDS found that people had trouble typing dates, so test this |
| Pick a time | [Time picker](https://designsystem.digital.gov/components/time-picker/) | It has a label, and choosing a time doesn't submit the form |
| Enter a set format | [Input mask](https://designsystem.digital.gov/components/input-mask/) | **Avoid using this.** It failed 1 of 9 USWDS tests for WCAG 2.1 AA, and it's hard to recover from errors. Use a text input with a hint that explains the format |
| Pick a rough value | [Range slider](https://designsystem.digital.gov/components/range-slider/) | Arrow keys change the value, and screen readers read the value |

**Note:** This is not a full list of the complex inputs in USWDS. For patterns that aren't in USWDS, go to Custom components and reference [MagentaA11y components](https://www.magentaa11y.com/#/web-criteria/component/overview).

### Answer these in the ticket

1. What is the visible label for each field?
2. Which fields are required? How will people know?
3. Is a specific format needed, such as a date like MM/DD/YYYY, or a 5 digit zip code?
4. What can go wrong, and what will each error message say?
5. Does the field ask for the user's own information, such as their name or phone number?
6. Will people submit legal, financial, or personal data? If so, how can they check or undo it?

### Copy these into Acceptance Criteria of the ticket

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

_The text is in English here to keep the example short. Real text goes in translation files._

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

## Buttons and links

### Start with

| If clicking it will... | Use |
|---|---|
| Do something, such as save, submit, or open a modal | [Button](https://designsystem.digital.gov/components/button/) (`<button>`) |
| Go somewhere, such as another page or a section of this page | [Link](https://designsystem.digital.gov/components/link/) (`<a href>`) |

**Note:** We should prefer to style buttons and links as they are intended. However there may be intentional exceptions where a link can be styled like a button or vis-versa. However they should still act like their intended purpose and be announced appropriately to assitive technology.

### Answer these in the ticket

1. Does it do something or go somewhere?
2. What will the text say? Does it make sense by itself?
3. Is there only an icon? If so, what name should screen readers say?
4. Are there several with the same text, such as "Edit"? What makes each one different?
5. Does it open a new tab, a file, or another website?
6. Can it be unavailable? How will people know why?
7. What happens after someone clicks it? Where does focus go?

### Copy these into the ticket

Delete any that don't apply.

- [ ] Actions are buttons, and places to go are links. *(WCAG 4.1.2 A)*
- [ ] The text says what it does or where it goes. *(2.4.4 A for links, 2.4.6 AA for buttons)*
- [ ] Icon-only buttons and links have a name that screen readers can read. *(4.1.2 A; links also 2.4.4 A)*
- [ ] If there is visible text, the screen reader name includes those same words. *(2.5.3 A)*
- [ ] Buttons and links that do the same thing use the same name across pages. *(3.2.4 AA)*
- [ ] People can reach and use it with only a keyboard. *(2.1.1 A)*
- [ ] People can see when it has focus. *(2.4.7 AA)*
- [ ] Links inside text stand out by more than color alone. *(1.4.1 A)*
- [ ] Text contrast is at least 4.5:1, or 3:1 for large text. *(1.4.3 AA)*
- [ ] Icons and borders needed to understand or find the control, and its focus indicator, have at least 3:1 contrast. *(1.4.11 AA)*
- [ ] Moving focus to it doesn't start an action or change the page. *(3.2.1 A)*
- [ ] If it opens a new tab, people are told first. *(our pattern, not required by WCAG 2.1 AA)*
- [ ] If it's unavailable, the page says why and how to make it available. *(USWDS guidance)*

### For developers

- Don't make buttons from `<div>`, `<span>`, or `<img>`.
- Set `type="button"` unless the button submits a form.
- For icon-only buttons, use `usa-sr-only` text inside the button instead of `aria-label`. Hide the icon with `aria-hidden="true"`.
- For links that open a new tab, use `LinkWithIconComponent`. It adds the icon and the screen reader text.
- A native `disabled` button can't get keyboard focus. If you use `aria-disabled="true"`, you must also stop clicks and key presses.
- Put all text in translation files.

**Example of an icon-only button:**

```html
<button type="button" class="usa-button usa-button--unstyled">
  <svg class="usa-icon" aria-hidden="true" focusable="false">
    <use href="/path/to/sprite.svg#delete"></use>
  </svg>
  <span class="usa-sr-only">Delete pay stub from May 1</span>
</button>
```

_The text is in English here to keep the example short. Real text goes in translation files._

**Exception:** some links in the help modal change what the modal shows. They are links with `role="button"`, plus code that makes the Space key work. Don't copy this. Use a `<button>` when you can.

### How to check

1. Put away your mouse. Use Tab to reach it. Can you see the focus?
2. Press Enter. For a button, try Space too.
3. Turn on a Screen Reader. Does it say the right name, and "button" or "link"?
4. Read the text by itself. Does it still make sense?

### Learn more

- [USWDS: Button](https://designsystem.digital.gov/components/button/)
- [USWDS: Link](https://designsystem.digital.gov/components/link/)
- [MagentaA11y: button](https://www.magentaa11y.com/web-criteria/component/button)
- [MagentaA11y: link](https://www.magentaa11y.com/web-criteria/component/link)
