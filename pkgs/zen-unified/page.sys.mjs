// Brings the full screen of a page back after another tab was selected.
//
// Every frame on the way to what is shown in full screen reports itself, the innermost one last.

import { setTimeout } from "resource://gre/modules/Timer.sys.mjs";

export class UnifiedDesktopParent extends JSWindowActorParent {
  receiveMessage() {
    const browser = this.browsingContext.top.embedderElement;
    if (browser) {
      browser.unifiedFullscreenPage = new WeakRef(this);
    }
  }

  async enter() {
    try {
      return await this.sendQuery("enter");
    } catch {
      return false; // the page is gone
    }
  }
}

export class UnifiedDesktopChild extends JSWindowActorChild {
  #element = null;

  handleEvent() {
    let element = this.document.fullscreenElement;
    // A player inside a web component is only visible as that component.
    for (let inner; (inner = element?.openOrClosedShadowRoot?.fullscreenElement); ) {
      element = inner;
    }
    if (element) {
      this.#element = new WeakRef(element);
      this.sendAsyncMessage("entered");
    }
  }

  // Privileged code needs no click for this, but the page has to have the focus, which takes a moment.
  async receiveMessage() {
    for (let tries = 0; tries < 25; tries++) {
      const element = this.#element?.deref();
      if (!element?.isConnected) {
        return false;
      }
      if (this.browsingContext.top.isActive && this.document.hasFocus()) {
        try {
          await element.requestFullscreen();
          return true;
        } catch {}
      }
      await new Promise(resolve => setTimeout(resolve, 20));
    }
    return false;
  }
}
