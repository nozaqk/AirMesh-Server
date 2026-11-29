import test from "node:test";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { existsSync, readFileSync, readdirSync } from "node:fs";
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
  // The verdict is the report file the binary writes; see the next test for why.
  assert.match(release, /airmesh-selftest\.log/);
  assert.match(release, /self-test: PASS/);
});

test("self-test verdict comes from a report file, not stdout", () => {
  // The desktop binary is a GUI-subsystem executable: on Windows it has no console, so
  // stdout capture in CI is empty even when the run succeeded. Both the app and every
  // pipeline that gates a release must therefore agree on the report file.
  const main = readFileSync(join(root, "desktop", "src", "main.cpp"), "utf8");
  assert.match(main, /airmesh-selftest\.log/);
  assert.match(main, /self-test: PASS all screens loaded from the bundled resources/);

  for (const file of [".github/workflows/ci.yml", ".github/workflows/release.yml"]) {
    const wf = readFileSync(join(root, file), "utf8");
    assert.match(wf, /self-test: PASS/, `${file} must read the report file`);
    assert.match(wf, /airmesh-selftest\.log/, `${file} must look for the report file`);
  }
});

test("every QML file is registered in the Qt QML module", () => {
  const cmake = readFileSync(join(root, "desktop", "CMakeLists.txt"), "utf8");
  const moduleBlock = cmake.slice(cmake.indexOf("qt_add_qml_module"), cmake.indexOf("qt_add_resources"));
  const registered = new Set(
    [...moduleBlock.matchAll(/qml\/[\w./-]+\.qml/g)].map((m) => m[0])
  );

  const walk = (dir) => {
    const out = [];
    for (const entry of readdirSync(join(root, "desktop", "qml", dir), { withFileTypes: true })) {
      const rel = dir ? `${dir}/${entry.name}` : entry.name;
      if (entry.isDirectory()) out.push(...walk(rel));
      else if (entry.name.endsWith(".qml")) out.push(`qml/${rel}`);
    }
    return out;
  };
  const onDisk = walk("");

  // A component that exists but is not in the module is simply absent at runtime, which
  // makes the screen that uses it fail to load - exactly the blank-window failure.
  const missing = onDisk.filter((f) => !registered.has(f));
  assert.deepEqual(missing, [], `QML files missing from the module: ${missing.join(", ")}`);
  assert.ok(registered.size >= onDisk.length);
});
