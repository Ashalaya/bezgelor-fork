// ToastDismiss: a flash notice (core_components.ex, flash/1) closes itself after data-timeout
// milliseconds, the way a click on it does (the notice's own phx-click clears the flash and hides it).
// The timer waits while the pointer is over the notice or a control inside it has focus, and starts
// over when the pointer leaves. A click still closes it at once.
export const ToastDismiss = {
  mounted() {
    this.timeout = parseInt(this.el.dataset.timeout, 10)
    this.timer = null

    this.el.addEventListener("mouseenter", () => this.stop())
    this.el.addEventListener("mouseleave", () => this.start())
    this.el.addEventListener("focusin", () => this.stop())
    this.el.addEventListener("focusout", () => this.start())

    this.start()
  },

  // A new notice patched into this element (the same id, another message): its own time.
  updated() {
    this.timeout = parseInt(this.el.dataset.timeout, 10)
    this.start()
  },

  destroyed() {
    this.stop()
  },

  start() {
    this.stop()
    if (!(this.timeout > 0)) return
    this.timer = setTimeout(() => {
      this.timer = null
      if (this.el.isConnected) this.el.click()
    }, this.timeout)
  },

  stop() {
    if (this.timer) clearTimeout(this.timer)
    this.timer = null
  },
}
