// Test helper: browser globals jsdom-global does not expose (uPlot reads matchMedia and
// devicePixelRatio when it loads; the side bar uses MutationObserver). Import before the module
// under test.
if (typeof window !== "undefined" && !window.matchMedia) {
  window.matchMedia = () => ({ matches: false, addListener() {}, removeListener() {}, addEventListener() {}, removeEventListener() {} });
}
if (typeof window !== "undefined") global.matchMedia = window.matchMedia;
if (typeof global.devicePixelRatio === "undefined") global.devicePixelRatio = 1;
if (typeof global.MutationObserver === "undefined") global.MutationObserver = window.MutationObserver;
