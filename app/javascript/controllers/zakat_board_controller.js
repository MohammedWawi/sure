import { Controller } from "@hotwired/stimulus";

// Two columns of account cards on Settings > Zakat: counted or not (assets),
// deducted or not (liabilities). Dropping a card on the other column submits
// that card's move form; the button on each card does the same without
// dragging.
export default class extends Controller {
  static targets = ["column", "card"];

  start(event) {
    const card = event.currentTarget;
    event.dataTransfer.effectAllowed = "move";
    event.dataTransfer.setData("text/plain", card.id);
    card.classList.add("opacity-50");
  }

  end(event) {
    event.currentTarget.classList.remove("opacity-50");
    this.#clearHighlights();
  }

  over(event) {
    event.preventDefault();
    event.dataTransfer.dropEffect = "move";
    event.currentTarget.classList.add("border-primary");
  }

  leave(event) {
    if (event.currentTarget.contains(event.relatedTarget)) return;
    event.currentTarget.classList.remove("border-primary");
  }

  drop(event) {
    event.preventDefault();
    this.#clearHighlights();

    const column = event.currentTarget;
    const card = this.cardTargets.find(
      (item) => item.id === event.dataTransfer.getData("text/plain"),
    );
    if (!card || column.contains(card)) return;

    const form = card.querySelector("[data-zakat-board-target='form']");
    const counted = card.querySelector("[data-zakat-board-target='counted']");
    if (!form || !counted) return;

    counted.value = column.dataset.counted;
    column.appendChild(card);
    form.requestSubmit();
  }

  #clearHighlights() {
    this.columnTargets.forEach((column) =>
      column.classList.remove("border-primary"),
    );
  }
}
