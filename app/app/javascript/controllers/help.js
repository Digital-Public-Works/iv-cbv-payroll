import { Controller } from "@hotwired/stimulus"
import { trackUserAction } from "../utilities/api"
import { activateWithSpace } from "../utilities/accessibility"
import {
  rebuildHelpModalFocusTrap,
  detachHelpModalFocusTrap,
} from "../utilities/helpModalFocusTrap"

export default class extends Controller {
  static targets = ["content"]

  activateWithSpace = activateWithSpace

  handleClick(event) {
    if (event.target.href?.includes("#help-modal")) {
      trackUserAction("ApplicantOpenedHelpModal", {
        source: event.target.dataset.source,
      })
    }
  }

  // When menu is in collapsed state, the focus does not move properly to the help modal
  closeMobileNavBeforeOpening = (event) => {
    if (!event.target.closest?.('[data-open-modal][aria-controls="help-modal"]')) return
    if (!document.body.classList.contains("usa-js-mobile-nav--active")) return

    document.querySelector(".usa-nav__close")?.click()
  }

  // The modal's content is swapped via Turbo Frame navigation (topic links,
  // Go Back) rather than closing/reopening the modal, which leaves USWDS's
  // focus trap pointing at stale, detached elements. Rebuild it after every
  // frame swap so Tab/Shift+Tab keep working. See helpModalFocusTrap.js.
  handleFrameLoad = () => {
    rebuildHelpModalFocusTrap(this.contentTarget)
  }

  // usa-modal never destroys the modal's content when it closes - it just
  // hides it with CSS classes on the wrapper it builds around the modal - so
  // the Turbo Frame inside keeps showing whatever topic was last viewed.
  //
  // All three ways of closing the modal (close button, overlay click,
  // Escape) end up toggling "is-visible" off the same wrapper element, so
  // watching for that class change catches all of them without needing to
  // hook each one individually.
  handleModalVisibilityChange = (mutations) => {
    const wrapper = this.element.closest(".usa-modal-wrapper")
    if (!wrapper) return

    const modalJustClosed =
      mutations.some((mutation) => mutation.target === wrapper) &&
      !wrapper.classList.contains("is-visible")
    if (modalJustClosed) {
      detachHelpModalFocusTrap()
      document.querySelector("#help_modal_content").src = this.element.dataset.helpUrl
      this.returnFocusToMenuIfOpenerHidden(wrapper)
    }
  }

  // In a collapsed menu state, the Help link is hidden.
  // Return focus to the menu button instead.
  returnFocusToMenuIfOpenerHidden(wrapper) {
    const opener = wrapper.dataset.opener && document.getElementById(wrapper.dataset.opener)
    console.log(opener)
    console.log(opener.getClientRects().length > 0)
    if (!opener || opener.getClientRects().length > 0) return

    const menuButton = document.querySelector(".usa-menu-btn")
    if (!menuButton || getComputedStyle(menuButton).display === "none") return

    menuButton.focus()
  }

  connect() {
    // USWDS doesn't set aria-modal. VoiceOver needs it to keep rotor options inside the the dialog.
    this.element.closest(".usa-modal-wrapper")?.setAttribute("aria-modal", "true")
    document.addEventListener("click", this.handleClick)
    document.addEventListener("click", this.closeMobileNavBeforeOpening, { capture: true })
    this.contentTarget.addEventListener("turbo:frame-load", this.handleFrameLoad)
    this.modalVisibilityObserver = new MutationObserver(this.handleModalVisibilityChange)
    this.modalVisibilityObserver.observe(document.body, {
      subtree: true,
      attributes: true,
      attributeFilter: ["class"],
    })
  }

  disconnect() {
    document.removeEventListener("click", this.handleClick)
    document.removeEventListener("click", this.closeMobileNavBeforeOpening, { capture: true })
    this.contentTarget.removeEventListener("turbo:frame-load", this.handleFrameLoad)
    this.modalVisibilityObserver.disconnect()
  }
}
