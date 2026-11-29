// The live download count, on its own small-print line under the hero.
//
// index.html already reserves the line (a non-breaking space holds its
// height), so filling it in never moves the page. It stays blank until the
// total reaches MIN_DISPLAY_COUNT, and on any failure: no number is the
// designed fallback, so nothing is logged either.

export const MIN_DISPLAY_COUNT = 500;

// Rounded down, with a plus: a mark already passed reads better than a running
// tally, and stays true until the next one. Whole hundreds up to 9,999, then
// the two leading digits.
//
// formatDownloadCount(548)          → "500+ downloads"
// formatDownloadCount(1284)         → "1,200+ downloads"
// formatDownloadCount(15800)        → "15,000+ downloads"
// formatDownloadCount(128400)       → "120,000+ downloads"
// formatDownloadCount(1284, "zh")   → "1,200+ 次下载"
export function formatDownloadCount(n, lang = "en") {
  const step = Math.max(100, 10 ** (String(Math.floor(n)).length - 2));
  const passed = Math.floor(n / step) * step;
  const number = `${passed.toLocaleString("en-US")}+`;
  return lang.toLowerCase().startsWith("zh") ? `${number} 次下载` : `${number} downloads`;
}

export async function showDownloadCount() {
  const line = document.querySelector("[data-download-count]");
  if (!line) return;
  try {
    const response = await fetch("/api/downloads");
    if (!response.ok) return;
    const { total } = await response.json();
    if (!Number.isFinite(total) || total < MIN_DISPLAY_COUNT) return;
    line.textContent = formatDownloadCount(total, document.documentElement.lang);
    line.removeAttribute("aria-hidden");
  } catch {
    // Offline, a non-JSON reply (plain `npm run dev` has no api/), or anything
    // else: stay blank.
  }
}
