import { Controller } from "@hotwired/stimulus"

// Shows the webhook URL field only when webhook is the chosen channel.
export default class extends Controller {
  static targets = ["url"]

  connect() {
    this.pick()
  }

  pick() {
    const chosen = this.element.querySelector("input[name$='[channel]']:checked")
    const webhook = !chosen || chosen.value === "webhook"
    this.urlTarget.hidden = !webhook
    const input = this.urlTarget.querySelector("input")
    if (input) input.required = webhook
  }
}
