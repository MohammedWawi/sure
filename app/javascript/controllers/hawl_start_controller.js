import { Controller } from "@hotwired/stimulus";

export default class extends Controller {
  static targets = ["manual", "date", "details"];

  connect() {
    this.sync();
  }

  sync() {
    const manual = this.manualTarget.checked;
    this.detailsTarget.hidden = !manual;
    this.dateTarget.disabled = !manual;
    this.dateTarget.required = manual;
  }
}
