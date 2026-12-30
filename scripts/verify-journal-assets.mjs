import { createHash } from "node:crypto";
import { readFileSync, readdirSync, statSync } from "node:fs";
import { join } from "node:path";

export const modelHash = "501f605d088f5b988791a00ae19ed46985ed7c48144f364b2f3f1f951c9b2083";

function requireFile(path) {
  const file = statSync(path, { throwIfNoEntry: false });
  if (!file?.isFile() || !file.size) {
    throw Error(`Missing or empty Journal typing asset: ${path}`);
  }
}

function resourceBundle(app, target) {
  const names = readdirSync(app).filter(name => name.endsWith(`_${target}.bundle`));
  if (names.length !== 1) throw Error(`Expected one resource bundle for ${target}`);
  return join(app, names[0]);
}

function requireDictionary(bundle, name) {
  const path = join(bundle, name);
  if (!statSync(path, { throwIfNoEntry: false })?.isDirectory()) {
    throw Error(`Missing Journal typing dictionary: ${path}`);
  }
  const files = readdirSync(path, { recursive: true, withFileTypes: true });
  if (!files.some(file => file.isFile() && !file.name.startsWith("."))) {
    throw Error(`Empty Journal typing dictionary: ${path}`);
  }
}

// These are the main bundle and SwiftPM resource locations used by the keyboard.
export function verifyJournalAssets(app, expectedHash = modelHash) {
  requireFile(join(app, "journal-native.js"));
  const model = join(resourceBundle(app, "PlaygroundEngine"), "model.gguf");
  requireFile(model);
  if (createHash("sha256").update(readFileSync(model)).digest("hex") !== expectedHash) {
    throw Error("Archived Journal typing model checksum mismatch");
  }
  const dictionary = resourceBundle(app, "KanaKanjiConverterModuleWithDefaultDictionary");
  requireDictionary(dictionary, "Dictionary");
  requireDictionary(dictionary, "EmojiDictionary");
}
