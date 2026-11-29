import { test } from "node:test";
import assert from "node:assert/strict";
import { formatDownloadCount, MIN_DISPLAY_COUNT } from "../src/download-count.js";

test("under 10,000 it rounds down to the hundred it has passed", () => {
  assert.equal(formatDownloadCount(500), "500+ downloads");
  assert.equal(formatDownloadCount(548), "500+ downloads");
  assert.equal(formatDownloadCount(599), "500+ downloads");
  assert.equal(formatDownloadCount(600), "600+ downloads");
  assert.equal(formatDownloadCount(999), "900+ downloads");
  assert.equal(formatDownloadCount(1000), "1,000+ downloads");
  assert.equal(formatDownloadCount(1284), "1,200+ downloads");
  assert.equal(formatDownloadCount(9999), "9,900+ downloads");
});

test("from 10,000 up it keeps the two leading digits", () => {
  assert.equal(formatDownloadCount(10000), "10,000+ downloads");
  assert.equal(formatDownloadCount(15800), "15,000+ downloads");
  assert.equal(formatDownloadCount(99999), "99,000+ downloads");
  assert.equal(formatDownloadCount(128400), "120,000+ downloads");
  assert.equal(formatDownloadCount(1284000), "1,200,000+ downloads");
});

test("the first number ever shown is a round one", () => {
  assert.equal(formatDownloadCount(MIN_DISPLAY_COUNT), "500+ downloads");
});

test("the Chinese page rounds the same way", () => {
  assert.equal(formatDownloadCount(548, "zh-Hans"), "500+ 次下载");
  assert.equal(formatDownloadCount(15800, "zh"), "15,000+ 次下载");
});
