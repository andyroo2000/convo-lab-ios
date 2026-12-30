import { createHash } from "node:crypto";
import { verifyJournalAssets } from "./verify-journal-assets.mjs";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdtempSync, mkdirSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { after, test } from "node:test";
import { verifyRuntimeFrameworks } from "./verify-ios-runtime.mjs";

const root = mkdtempSync(join(tmpdir(), "convolab-runtime-test-"));
after(() => rmSync(root, { recursive: true, force: true }));

function buildApp(name, includeRuntimePath) {
  const app = join(root, `${name}.app`);
  const framework = join(app, "Frameworks", "Example.framework", "Example");
  mkdirSync(join(app, "Frameworks", "Example.framework"), { recursive: true });
  writeFileSync(join(app, "Info.plist"), `<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleExecutable</key><string>Fixture</string></dict></plist>`);
  writeFileSync(join(app, "library.c"), "int example(void) { return 0; }");
  writeFileSync(join(app, "main.c"), "int example(void); int main(void) { return example(); }");
  execFileSync("xcrun", ["clang", "-dynamiclib", join(app, "library.c"), "-o", framework,
    "-install_name", "@rpath/Example.framework/Example"]);
  const runtimeFlags = includeRuntimePath ? ["-Wl,-rpath,@executable_path/Frameworks"] : [];
  execFileSync("xcrun", ["clang", join(app, "main.c"), framework, "-o", join(app, "Fixture"), ...runtimeFlags]);
  return { app, framework };
}

test("rejects a real linked app with its framework embedded but no runtime path", () => {
  const { app } = buildApp("MissingPath", false);
  assert.throws(() => verifyRuntimeFrameworks(app), /Missing LC_RPATH/);
});

test("accepts a linked app that can launch using its embedded framework", () => {
  const { app } = buildApp("Valid", true);
  assert.doesNotThrow(() => verifyRuntimeFrameworks(app));
  execFileSync(join(app, "Fixture"));
});

test("rejects a runtime path whose required framework is absent", () => {
  const { app, framework } = buildApp("MissingFramework", true);
  rmSync(framework);
  assert.throws(() => verifyRuntimeFrameworks(app), /Missing embedded runtime framework/);
});

test("a release archive needs the Journal script, verified model and both dictionaries", () => {
  const app = join(root, "Typing.app");
  const engine = join(app, "JournalTypingEngine_PlaygroundEngine.bundle");
  const bundle = join(app, "JournalTypingEngine_KanaKanjiConverterModuleWithDefaultDictionary.bundle");
  const hash = createHash("sha256").update("model").digest("hex");
  const check = () => verifyJournalAssets(app, hash);
  mkdirSync(engine, { recursive: true });
  assert.throws(check, /journal-native.js/);
  writeFileSync(join(app, "journal-native.js"), "void 0");
  assert.throws(check, /model.gguf/);
  writeFileSync(join(engine, "model.gguf"), "broken");
  assert.throws(check, /checksum/);
  writeFileSync(join(engine, "model.gguf"), "model");
  assert.throws(check, /Expected one resource bundle for KanaKanji/);
  mkdirSync(bundle);
  for (const name of ["Dictionary", "EmojiDictionary"]) {
    const folder = join(bundle, name);
    assert.throws(check, new RegExp(`Missing Journal typing dictionary: .*/${name}$`));
    mkdirSync(folder, { recursive: true });
    assert.throws(check, /Empty Journal/);
    writeFileSync(join(folder, "data"), "fixture");
  }
  assert.doesNotThrow(check);
});
