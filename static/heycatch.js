// HeyCatch analytics (https://heycatch.ai/agents.md). A same-origin module, because the pages allow no inline script;
// it is loaded from the <head> of every page and imports the SDK from esm.sh, pinned to an exact stable version.
// To update: `npm view @heycatch/sdk version`, never a version with a "-" in it.
import { analytics } from "https://esm.sh/@heycatch/sdk@0.8.6";

// Not inside the iPhone app's web views: its App Store privacy answers say it carries no analytics SDK. Without init
// every SDK call below does nothing.
const inApp = /LineupLabApp\//.test(navigator.userAgent) || !!window.Capacitor?.isNativePlatform?.();
if (!inApp) {
  analytics.init({
    projectKey: "hck_pk_6igdverpklEpyPEaskyt2SgV1NElEBSg",   // publishable, like any web analytics key
    install: { framework: "web", agent: "claude-code" },
    requestBatching: false,   // "/", "/welcome" and "/play" are separate page loads
  });
}

// app.js and landing.js run before this module, so they leave their calls in window.heycatchCalls. Replay those, then
// run each new one as it comes.
const run = ([method, ...args]) => analytics[method](...args);
const waiting = window.heycatchCalls || [];
window.heycatchCalls = { push: run };
waiting.forEach(run);

// The SDK reads the utm tags when it starts and tidies its own short links. Do the same for our other tagged links.
setTimeout(() => {
  const keys = [...new URLSearchParams(location.search).keys()];
  if (keys.length && keys.every((k) => k === "src" || k.startsWith("utm_"))) {
    history.replaceState(history.state, "", location.pathname + location.hash);
  }
}, 1500);
