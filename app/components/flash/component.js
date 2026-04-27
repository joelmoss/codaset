import toast from "/lib/toast";

class Flash extends HTMLElement {
  static observedAttributes = ["data-flash-alert", "data-flash-notice"];

  attributeChangedCallback(name, _oldValue, newValue) {
    if (newValue === null) return;

    if (name === "data-flash-alert") {
      toast.warning(newValue);
    } else if (name === "data-flash-notice") {
      toast.success(newValue);
    }

    // remove the attribute so the same flash can be shown again later if needed
    this.removeAttribute(name);
  }
}

!customElements.get("codaset-flash") &&
  customElements.define("codaset-flash", Flash);
