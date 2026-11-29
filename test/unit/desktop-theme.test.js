import test from "node:test";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { existsSync, readFileSync, rmSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..", "..");
const headerPath = join(root, "desktop", "build", "generated", "ThemeTokens.h");

test("theme.js evaluates to a plain token object", () => {
  const source = readFileSync(join(root, "desktop", "qml", "theme.js"), "utf8");
  const withoutComments = source.replace(/^\s*\/\/.*$/gm, "");
  const tokens = new Function(`return (${withoutComments.trim()});`)();
  assert.equal(typeof tokens, "object");
  // The UI relies on these specific tokens existing.
  for (const key of ["bg", "surface", "border", "textPrimary", "accent", "danger", "gutter", "radiusMd"]) {
    assert.ok(key in tokens, `theme token "${key}" is missing`);
  }
  assert.equal(typeof tokens.gutter, "number");
});

test("the desktop app compiles its theme instead of loading it at runtime", () => {
  const mainCpp = readFileSync(join(root, "desktop", "src", "main.cpp"), "utf8");
  // A runtime resource lookup could fail silently and leave the window unbuildable.
  assert.doesNotMatch(mainCpp, /QJSEngine/);
  assert.doesNotMatch(mainCpp, /:\/qt\/qml\/AirMeshDesktop\/qml\/theme\.js/);
  assert.match(mainCpp, /ThemeTokens::toVariantMap\(\)/);
  // Failures must be reported, not swallowed.
  assert.match(mainCpp, /rootObjects\(\)\.isEmpty\(\)/);
  assert.match(mainCpp, /--self-test/);
});

test("the theme generator produces a header matching theme.js", () => {
  execFileSync(process.execPath, [join(root, "scripts", "generate-theme-header.js")], { cwd: root });
  assert.ok(existsSync(headerPath), "ThemeTokens.h was not generated");
  const header = readFileSync(headerPath, "utf8");
  const source = readFileSync(join(root, "desktop", "qml", "theme.js"), "utf8");
  const tokens = new Function(`return (${source.replace(/^\s*\/\/.*$/gm, "").trim()});`)();

  for (const [key, value] of Object.entries(tokens)) {
    assert.match(header, new RegExp(`"${key}"`), `generated header is missing "${key}"`);
    if (typeof value === "string") {
      assert.ok(header.includes(value), `generated header is missing the value for "${key}"`);
    }
  }
  assert.match(header, /namespace ThemeTokens/);
  assert.match(header, /inline QVariantMap toVariantMap\(\)/);
});

test("release packaging launches the shipped binary before publishing", () => {
  const release = readFileSync(join(root, ".github", "workflows", "release.yml"), "utf8");
  // Publishing a UI that cannot open its own window is what this guards against.
  const selfTests = release.match(/--self-test/g) || [];
  assert.ok(selfTests.length >= 3, `expected a self-test per platform, found ${selfTests.length}`);
  assert.match(release, /all screens loaded from the bundled resources/);
});
