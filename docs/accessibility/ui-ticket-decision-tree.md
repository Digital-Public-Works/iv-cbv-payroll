# What are you changing?

**Start with your ticket.** Answer every question below. A change can have more than one "yes."

| # | Does the change... | If yes, go to |
|---|---|---|
| 1 | Ask people to type, choose, or select something? Could their answer result in an error being shown? | [**Forms and errors**](#forms-and-errors) |
| 2 | Require people to click to do an action or go somewhere? | [**Buttons and links**](#buttons-and-links) |
| 3 | Add or change a picture, logo, chart, or icon? | [**Images and icons**](#images-and-icons) |
| 4 | Open a window on top of the page? | [**Modals**](#modals) |
| 5 | Change part of the page without loading a new page? | [**Dynamic updates**](#dynamic-updates) |
| 6 | Use a control that plain HTML or USWDS doesn't provide, or one from an outside company (like Argyle)? | [**Custom components**](#custom-components) |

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

---
---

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
3. Repeat with a screen reader. Listen for the label, hint, and error.
4. Check that errors still make sense without color.

### Learn more

- [USWDS: Form](https://designsystem.digital.gov/components/form/)
- [MagentaA11y: hint, help, or error](https://www.magentaa11y.com/web-criteria/component/help-hint-error) *(skip its `role="alert"` example)*
- [A11y Project checklist](https://www.a11yproject.com/checklist/)


---
[Return to top](#what-are-you-changing)

---
---


## Buttons and links

### Start with

| If clicking it will... | Use |
|---|---|
| Do something, such as save, submit, or open a modal | [Button](https://designsystem.digital.gov/components/button/) (`<button>`) |
| Go somewhere, such as another page or a section of this page | [Link](https://designsystem.digital.gov/components/link/) (`<a href>`) |

**Note:** We should prefer to style buttons and links as they are intended. However there may be intentional exceptions where a link can be styled like a button or vice versa. However they should still act like their intended purpose and be announced appropriately to assistive technology.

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

---
[Return to top](#what-are-you-changing)

---
---

## Images and icons

### Start with

Ask: **if this picture disappeared, would people lose information?**

| If the picture... | It is... | Do this |
|---|---|---|
| Adds nothing new, or repeats nearby text | Decorative | Hide it: `alt=""` for images, `aria-hidden="true"` for icons |
| Gives context or information that isn't in nearby text | Meaningful | Describe the information in a few words |
| Is the only thing inside a button or link | A control | Name the action or place. Also see [Buttons and links](#buttons-and-links) |
| Is a chart or diagram | Complex | Give a short name, and put the full information in text or a table |
| Contains words | Not allowed, except logos | Take the words out of the picture and put them on the page as text |

### Answer these in the ticket

1. Is each picture decorative, meaningful, a control, or complex?
2. If it isn't decorative, what should screen readers say?
3. Does color or shape carry meaning, such as a green check? What text says the same thing?
4. Does it move? Does it start by itself? How can people stop it?

### Copy these into the ticket

Delete any that don't apply.

- [ ] Meaningful pictures have a short text description. *(WCAG 1.1.1 A)*
- [ ] Screen readers skip decorative pictures. *(1.1.1 A)*
- [ ] Picture-only buttons and links are named for what they do or where they go. *(1.1.1 A, 4.1.2 A; links also 2.4.4 A)*
- [ ] Charts and diagrams have their full information in text or a table. *(1.1.1 A)*
- [ ] Color is not the only way to understand a picture. *(1.4.1 A)*
- [ ] Parts of a picture needed to understand it have at least 3:1 contrast. *(1.4.11 AA)*
- [ ] Pictures don't contain words, except logos. All other text is on the page. *(our rule, stricter than 1.4.5 AA)*
- [ ] People can pause, stop, or hide movement that starts by itself, lasts more than 5 seconds, and appears with other content. This doesn't apply if the movement is essential. *(2.2.2 A)*
- [ ] Nothing flashes more than 3 times in one second. *(simple rule that meets 2.3.1 A)*

### For developers

- Every `<img>` needs an `alt`. Use `alt=""` if it's decorative.
- Hide decorative icons with `aria-hidden="true"`.
- If an icon needs a name, add `usa-sr-only` text next to it and hide the icon with `aria-hidden="true"`. Don't use `<title>` or a `title` attribute to name it. Some USWDS examples use `<title>`, but that isn't our pattern.
- Don't write "image of" in the description. Screen readers already say it's an image.
- Put descriptions in translation files.

**Examples:**

```html
<!-- Decorative: does not add context or information and -->
<img src="/path/to/decorative.png" alt="">
<span>Text that has all available context</span>

<!-- Meaningful: the icon is the only sign of success -->
<svg class="usa-icon" aria-hidden="true" focusable="false">
  <use href="/path/to/sprite.svg#check_circle"></use>
</svg>
<span class="usa-sr-only">Connected</span>
```

_The text is in English here to keep the examples short. Real text goes in translation files._

**In our app:** employer logos use `alt=""` because the employer's name is already in the text.

### How to check

1. Turn on a screen reader and move through the page. Are decorative pictures skipped?
2. Listen to each description. Does it give the same information as the picture?
3. View the page in grayscale. Does everything still make sense?
4. Switch to Spanish. Are the descriptions in Spanish too?

### Learn more

- [W3C: tips for good alt text](https://www.w3.org/WAI/tutorials/images/tips/)
- [W3C: alt decision tree](https://www.w3.org/WAI/tutorials/images/decision-tree/)
- [USWDS: Icon](https://designsystem.digital.gov/components/icon/)
- [MagentaA11y: informative image](https://www.magentaa11y.com/web-criteria/component/informative-image)
- [MagentaA11y: decorative image](https://www.magentaa11y.com/web-criteria/component/decorative-image)

---
[Return to top](#what-are-you-changing)

---
---

## Modals

### Start with

A modal is a window that opens on top of the page and blocks the rest of it. **Use one only as a last resort.**

| If you need to... | Use |
|---|---|
| Show a form error | A message next to the field. See [Forms and errors](#forms-and-errors) |
| Show a success or warning message | An alert on the page |
| Guide people through several steps | A new page |
| Get a quick decision before people continue | [USWDS modal](https://designsystem.digital.gov/components/modal/) |

### Answer these in the ticket

1. Why does this need to be a modal?
2. What opens it? If it opens by itself, why?
3. What is its heading?
4. What does each button say?
5. How can people close it? Must they choose something first?
6. Where does focus go when it closes?
7. Is there a time limit? How can people get more time?

### Copy these into the ticket

Delete any that don't apply.

- [ ] The modal has a clear heading. Screen readers announce it and say it's a dialog. *(WCAG 2.4.6 AA, 4.1.2 A)*
- [ ] When it opens, focus moves into it. *(2.4.3 A)*
- [ ] While it's open, people can't reach the page behind it with a keyboard or screen reader. *(2.4.3 A)*
- [ ] People can use everything in it, and leave it, with only a keyboard. *(2.1.1 A, 2.1.2 A)*
- [ ] Escape closes it, unless people must choose something first. *(our pattern)*
- [ ] When it closes, focus returns to what opened it, or to the next logical place. *(2.4.3 A)*
- [ ] People can see where focus is. *(2.4.7 AA)*
- [ ] It doesn't open just because something gets focus or an answer is chosen. *(3.2.1 A, 3.2.2 A)*
- [ ] Nothing is cut off at 400% zoom, and people don't have to scroll sideways. *(1.4.10 AA)*
- [ ] If time is limited, people are warned and have at least 20 seconds to ask for more with a simple action. They can do this at least 10 times. WCAG lists other choices and exceptions. *(2.2.1 A)*

### For developers

- Use the USWDS modal. Don't build your own.
- Point `aria-labelledby` to the heading. If a short message should also be read, point `aria-describedby` to it.
- Put the close button last in the code.
- Use `data-force-action` only when people must choose. Always include a way out.
- If the content changes while the modal is open, check focus again.
- Put all text in translation files.

**Example:**

```html
<button type="button" class="usa-button" aria-controls="remove-job-modal" data-open-modal>
  Remove job
</button>

<div class="usa-modal" id="remove-job-modal"
     aria-labelledby="remove-job-heading" aria-describedby="remove-job-description">
  <div class="usa-modal__content">
    <div class="usa-modal__main">
      <h2 class="usa-modal__heading" id="remove-job-heading">Remove this job?</h2>
      <p id="remove-job-description">You can add it again later.</p>
      <div class="usa-modal__footer">
        <button type="button" class="usa-button" data-close-modal>Yes, remove job</button>
        <button type="button" class="usa-button usa-button--outline" data-close-modal>No, keep job</button>
      </div>
    </div>
    <button type="button" class="usa-button usa-modal__close" data-close-modal>
      <svg class="usa-icon" aria-hidden="true" focusable="false">
        <use href="/path/to/sprite.svg#close"></use>
      </svg>
      <span class="usa-sr-only">Close</span>
    </button>
  </div>
</div>
```

_The text is in English here to keep the example short. Real text goes in translation files._

**Argyle's modal:** Argyle controls what's inside. Our code handles how focus enters and leaves. Change one focus behavior at a time, and test after each change.

### How to check

1. Open it with a keyboard. Does focus move inside?
2. Press Tab and Shift+Tab through the end and beginning of the modal. Does focus stay inside?
3. Press Escape. Does it close, and does focus return to the right place?
4. Open it with a screen reader. Do you hear the heading and "dialog"?
5. With a screen reader, try to reach the page behind it. You shouldn't be able to.
6. Close it. Can the screen reader read the page again?
7. Zoom to 400%. Can you reach everything?

### Learn more

- [USWDS: Modal](https://designsystem.digital.gov/components/modal/)
- [USWDS: modal accessibility tests](https://designsystem.digital.gov/components/modal/accessibility-tests/)
- [MagentaA11y: modal dialog](https://www.magentaa11y.com/web-criteria/component/modal-dialog)
- [APG: modal dialog](https://www.w3.org/WAI/ARIA/apg/patterns/dialog-modal/)

---
[Return to top](#what-are-you-changing)

---
---

## Dynamic updates

### Start with

A dynamic update changes part of the page without loading a new one.

| What changes? | What to do |
|---|---|
| A short status, such as "5 results found" | Announce it. Don't move focus |
| Progress, such as "Loading" or "Complete" | Announce the important changes, not every one |
| New content people asked for, such as another step | Move focus to its heading |
| The item with focus goes away | Move focus to the next logical place |
| A form error | See [Forms and errors](#forms-and-errors) |
| A window opens | See [Modals](#modals) |
| Something decorative | Don't announce it |

### Answer these in the ticket

1. What changes, and what causes it?
2. Do people need to know right away?
3. What exact words should screen readers say?
4. Should focus stay or move? If it moves, where?
5. What do people see and hear while they wait? What if it fails?
6. Does it update by itself? How can people stop it?
7. Does a message go away by itself? Can people find that information later?

### Copy these into the ticket

Delete any that don't apply.

- [ ] Screen readers announce status messages without moving focus. *(WCAG 4.1.3 AA)*
- [ ] Loading, success, and failure are shown in text, and not by color alone. *(1.1.1 A, 1.4.1 A)*
- [ ] Focus stays in a logical place and is never lost. *(2.4.3 A)*
- [ ] New content is in a logical reading order. *(1.3.2 A)*
- [ ] People can use new content with only a keyboard. *(2.1.1 A)*
- [ ] Choosing an option or typing doesn't cause an unexpected change of context, such as moving to a new page. *(3.2.2 A)*
- [ ] People can pause, stop, hide, or control updates that start by themselves and appear with other content. This doesn't apply if the updates are essential. *(2.2.2 A)*
- [ ] Important messages stay until people close them, or the information is available elsewhere. *(our pattern)*

### For developers

- For short status messages, use `updateAriaLiveRegion` in `app/app/javascript/utilities/accessibility.js`. It uses the `#live-announcer` area already on our pages.
- Don't add another live region if this one will work.
- Keep messages short, and don't announce every key press.
- `aria-live` controls when a message is read and it is **strongly prefered to use `polite`.** Use `assertive` only for absolutely critical information that should interrupt what people are hearing.
  - **`polite`:** waits for a pause before reading the message. Use it for statuses, such as "5 results found." `#live-announcer` already uses `polite`, and so does `role="status"`.
  - **`assertive`:** can interrupt right away, so people may miss what was being read. Use it only when waiting could cause harm, such as losing their work. `role="alert"` is `assertive` by default, so treat it the same way.
- `aria-atomic` controls how much of a live region is read when part of it changes.
  - **`true`:** reads the whole region for each update. If "Income, loading" changes to "Income, complete," people hear "Income, complete."
  - **`false`:** reads only the part that changed. If a list is adding items "May 1 pay stub completed" changes to "May 1 pay stub completed, June 1 paytstub completed", the second update would only announce, "June 1 paystub completed"
  - `aria-live` defaults to false, but `role="status"` and `role="alert"` default to `true`.
- Send one message at a time. A second message can replace the first before it's read.
- Don't announce a message **and** move focus to it. People may hear it twice.
- After a Turbo update, check that focus isn't lost.
- Put all text in translation files.

**Example:**

```js
import { updateAriaLiveRegion } from "@js/utilities/accessibility"

// The text comes from the page, where it's already translated
updateAriaLiveRegion(this.resultsHeadingTarget.textContent.trim())
```

**Example of a custom live region:**

```html
<div id="unique-status" aria-live="polite" aria-atomic="true" class="usa-sr-only">
  <!-- Dynamically updating text. -->
</div>
```

### How to check

1. Turn on a screen reader and cause the update. Do you hear the message once?
2. Cause several updates quickly. Do you hear the important ones?
3. Use only a keyboard. After the update, is focus still in a logical place?
4. Slow down your connection. Can you tell it's loading?
5. Make it fail. Do you see and hear what went wrong?

### Learn more

- [W3C: status messages](https://www.w3.org/WAI/WCAG21/Understanding/status-messages.html)
- [USWDS: Alert](https://designsystem.digital.gov/components/alert/)
- [MagentaA11y: alert](https://www.magentaa11y.com/web-criteria/component/alert-notification)
- [MagentaA11y: progress indicator](https://www.magentaa11y.com/web-criteria/component/progress-indicator)

---
[Return to top](#what-are-you-changing)

---
---

## Custom components

### Start with

A custom component is a control that plain HTML and USWDS don't provide. **Build one only as a last resort.**

Use the first option that works:

1. A plain HTML element
2. A USWDS component
3. A component already in our app that follows this guide
4. A new component that follows an [APG pattern](https://www.w3.org/WAI/ARIA/apg/patterns/)

For a component from an external vendor, see [Third Party components](#third-party-components) below.

### Answer these in the ticket

1. Why won't plain HTML or USWDS work?
2. **Name:** what should screen readers call it?
3. **Role:** what kind of control is it, such as a tab or switch?
4. **Value:** what does it hold, if anything, such as "50%"?
5. **State:** what can change, such as on or off, open or closed?
6. What does each key do?
7. Where does focus go when something changes?
8. Does it use dragging, swiping, or hovering? What is the other way to do it?

### Copy these into the ticket

Delete any that don't apply.

- [ ] Screen readers announce the correct name, role, value, and state. *(WCAG 4.1.2 A)*
- [ ] The name includes any visible label. *(2.5.3 A)*
- [ ] Groups and other relationships people can see are also in the code. *(1.3.1 A)*
- [ ] People can do everything with only a keyboard, and never get stuck. *(2.1.1 A, 2.1.2 A)*
- [ ] Focus moves in a logical order. *(2.4.3 A)*
- [ ] People can see where focus is. *(2.4.7 AA)*
- [ ] Focusing on it or changing its setting doesn't cause an unexpected change, such as opening a new page. *(3.2.1 A, 3.2.2 A)*
- [ ] States are shown by more than color. *(1.4.1 A)*
- [ ] Its important parts and states have at least 3:1 contrast. *(1.4.11 AA)*
- [ ] Swipes and gestures with more than one finger also work with a single tap or click, unless the gesture is essential. *(2.5.1 A)*
- [ ] Actions happen when people release the mouse or finger, or people can cancel or undo them. WCAG lists exceptions. *(2.5.2 A)*
- [ ] Extra content shown on hover or focus can be closed without moving, can be hovered over, and stays open until it's no longer needed. WCAG lists exceptions. *(1.4.13 AA)*
- [ ] Anything done by shaking or tilting has another way to do it and can be turned off. WCAG lists exceptions. *(2.5.4 A)*
- [ ] It works at 400% zoom without sideways scrolling. WCAG lists exceptions. *(1.4.10 AA)*

### For developers

- Start with the closest HTML element. For example, build a switch from a `<button>`.
- **A role is a promise.** `role="tab"` doesn't add keyboard support. You have to build it.
- Follow the keyboard steps in the matching APG pattern.
- Update ARIA states whenever the component changes.
- Don't use a `tabindex` above 0.
- Document its name, role, value, states, and keys.
- Put all text in translation files.

**Example of a switch:**

```html
<button type="button" role="switch" aria-checked="false" data-action="click->switch#toggle">
  Text message reminders
</button>
```

```js
toggle(event) {
  const button = event.currentTarget
  const isOn = button.getAttribute("aria-checked") === "true"
  button.setAttribute("aria-checked", String(!isOn))
}
```

This also needs styles that show on, off, and focus. Don't change the label when the switch changes.

_The text is in English here to keep the example short. Real text goes in translation files._

**In our app:** the employer search tabs are a good example to follow for tabs. See `app/app/views/cbv/employer_searches/show.html.erb` and `app/app/javascript/controllers/cbv/employer_search.js`. This applies only to the tabs. Don't copy how employer search handles errors.

### Third Party components

We're still responsible for the experience, even when another company controls the code (like Argyle).

- Check for accessibility documentation.
- Test the whole flow ourselves.
- Check how focus enters and leaves.
- Report problems to the vendor and track them.
- Plan another way for people to finish if they can't use it.

### How to check

1. Use only a keyboard. Compare it with the APG steps.
2. Use a screen reader. Do you hear the name, role, value, and state?
3. Change it. Do you hear the new state?
4. Use it on a phone with a screen reader.
5. Zoom to 400%. Can you still use it?
6. If you can, test with more than one screen reader and browser.

### Learn more

- [APG: read me first](https://www.w3.org/WAI/ARIA/apg/practices/read-me-first/)
- [APG: patterns](https://www.w3.org/WAI/ARIA/apg/patterns/)
- [APG: switch](https://www.w3.org/WAI/ARIA/apg/patterns/switch/)
- [MagentaA11y components](https://www.magentaa11y.com/#/web-criteria/component/overview)

---
[Return to top](#what-are-you-changing)

---
---
