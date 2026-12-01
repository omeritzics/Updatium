#!/bin/bash

# Translation Management Script
# This script helps manage translations by detecting, validating, and updating keys

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

TMP_FILES=("extract_keys.js" "used_keys.txt")

cleanup() {
    local exit_code=$?
    for f in "${TMP_FILES[@]}"; do
        rm -f "$f"
    done
    rm -f ./*.tmp
    exit "$exit_code"
}

trap cleanup EXIT INT TERM

echo "🌐 Translation Management Script"
echo "================================"

# Function to show help
show_help() {
    cat << EOF
Usage: $0 [OPTIONS]

Options:
  -c, --check          Check for missing translation keys only
  -u, --update         Update missing keys with English fallbacks
  -t, --translate      Auto-translate missing keys (requires LIBRETRANSLATE_API_KEY)
  -v, --validate       Validate JSON format and consistency
  -r, --remove-unused  Detect and remove unused translation keys
  -h, --help           Show this help message
EOF
}

require_cmd() {
    if ! command -v "$1" >/dev/null 2>&1; then
        echo "❌ Required command not found: $1" >&2
        exit 1
    fi
}

require_cmd node
require_cmd jq

# Function to extract used translation keys from Dart files
extract_used_keys() {
    echo "🔍 Extracting translation keys from Dart files..."

    # Create a script to extract translation keys from Dart files
    cat << 'EOF' > extract_keys.js
    const fs = require('fs');
    const path = require('path');

function extractKeysFromFile(filePath) {
  const content = fs.readFileSync(filePath, 'utf8');
  const keys = new Set();

  const patterns = [
    /tr\(\s*['"`]([^'"`]+)['"`]/g,
    /AppLocalizations\.of\(context\)!\.([a-zA-Z_][a-zA-Z0-9_]*)/g,
    /plural\(\s*['"`]([^'"`]+)['"`]/g,
    /['"`]([a-zA-Z_][a-zA-Z0-9_]*)['"`]\.tr\(\)/g,
  ];

  for (const pattern of patterns) {
    let match;
    while ((match = pattern.exec(content)) !== null) {
      const key = match[1];
      if (key && !/\s/.test(key)) {
        keys.add(key);
      }
    }
  }

  return Array.from(keys);
}

function findDartFiles(dir) {
  const files = [];
  if (!fs.existsSync(dir)) {
    return files;
  }

  function traverse(currentDir) {
    const entries = fs.readdirSync(currentDir, { withFileTypes: true });
    for (const entry of entries) {
      if (entry.name.startsWith('.') || entry.name === 'build') {
        continue;
      }
      const fullPath = path.join(currentDir, entry.name);
      if (entry.isDirectory()) {
        traverse(fullPath);
      } else if (entry.isFile() && entry.name.endsWith('.dart')) {
        files.push(fullPath);
      }
    }
  }

  traverse(dir);
  return files;
}

const libDir = path.resolve(process.cwd(), '..', 'lib');
const dartFiles = findDartFiles(libDir);
const allKeys = new Set();

for (const file of dartFiles) {
  for (const key of extractKeysFromFile(file)) {
    allKeys.add(key);
  }
}

const sortedKeys = Array.from(allKeys).sort();
fs.writeFileSync('used_keys.txt', sortedKeys.join('\n') + (sortedKeys.length ? '\n' : ''), 'utf8');
console.log(`🔍 Extracted ${sortedKeys.length} unique translation keys from ${dartFiles.length} Dart files`);
EOF

    node extract_keys.js
}

check_unused() {
    echo "🔍 Checking for unused translation keys..."
    extract_used_keys

    local template_file="en.json"
    if [ ! -f "$template_file" ]; then
        echo "❌ Missing template file: $template_file" >&2
        exit 1
    fi

    mapfile -t template_keys < <(jq -r 'keys[]' "$template_file" | sort -u)
    mapfile -t used_keys < <(sort -u used_keys.txt)

    declare -A used_map=()
    for k in "${used_keys[@]}"; do
        [ -n "$k" ] && used_map["$k"]=1
    done

    UNUSED_KEYS=()
    for key in "${template_keys[@]}"; do
        if [ -z "${used_map[$key]:-}" ]; then
            echo "❌ Unused key: $key"
            UNUSED_KEYS+=("$key")
        fi
    done

    if [ "${#UNUSED_KEYS[@]}" -gt 0 ]; then
        echo "⚠️ Found ${#UNUSED_KEYS[@]} unused translation keys"
        return 1
    fi

    echo "✅ All translation keys are in use"
    return 0
}

remove_unused() {
    echo "🗑️ Removing unused translation keys..."

    if check_unused; then
        echo "✅ No unused keys to remove"
        return 0
    fi

    local template_file="en.json"
    cp -- "$template_file" "${template_file}.backup"

    local keys_json
    keys_json=$(printf '%s\n' "${UNUSED_KEYS[@]}" | jq -R . | jq -s .)

    shopt -s nullglob
    for file in ./*.json; do
        local base
        base=$(basename "$file")
        if [[ "$base" == "package.json" || "$base" == "package-lock.json" || "$base" == *.backup ]]; then
            continue
        fi

        jq --argjson unused "$keys_json" 'del(.[$unused[]])' "$file" > "${file}.tmp"
        mv -- "${file}.tmp" "$file"
        echo "✅ Updated $base"
    done
    shopt -u nullglob

    echo "📁 Backup created: ${template_file}.backup"
}

check_missing() {
    echo "🔍 Checking for missing translation keys..."

    local template_file="en.json"
    if [ ! -f "$template_file" ]; then
        echo "❌ Missing template file: $template_file" >&2
        exit 1
    fi

    local missing_total=0
    local missing_files=()

    shopt -s nullglob
    for file in ./*.json; do
        local base
        base=$(basename "$file")
        if [[ "$base" == "$template_file" || "$base" == "package.json" || "$base" == "package-lock.json" || "$base" == *.backup ]]; then
            continue
        fi

        local missing
        missing=$(comm -23 <(jq -r 'keys[]' "$template_file" | sort -u) <(jq -r 'keys[]' "$file" | sort -u))

        if [ -n "$missing" ]; then
            local count
            count=$(printf '%s\n' "$missing" | wc -l)
            echo "❌ Missing keys in $base ($count):"
            printf '%s\n' "$missing"
            missing_total=$((missing_total + count))
            missing_files+=("$base")
        else
            echo "✅ All keys present in $base"
        fi
    done
    shopt -u nullglob

    if [ "$missing_total" -gt 0 ]; then
        echo "⚠️ Found $missing_total missing translation keys in: ${missing_files[*]}"
        return 1
    fi

    echo "✅ All translation files are up to date"
    return 0
}

ensure_dependencies() {
    if [ ! -d "node_modules" ]; then
        if [ -f "package-lock.json" ]; then
            npm ci
        else
            echo "⚠️ package-lock.json not found; running npm install" >&2
            npm install
        fi
    fi
}

update_missing() {
    echo "🔄 Adding missing translation keys..."
    ensure_dependencies
    if [ ! -f "standardize.mjs" ]; then
        echo "❌ Missing standardize.mjs" >&2
        exit 1
    fi
    node standardize.mjs
    echo "✅ Missing keys updated"
}

auto_translate() {
    echo "🤖 Auto-translating missing strings..."

    if [ -z "${LIBRETRANSLATE_API_KEY:-}" ]; then
        echo "❌ LIBRETRANSLATE_API_KEY environment variable is not set" >&2
        exit 1
    fi

    ensure_dependencies
    update_missing

    node - << 'EOF'
const fs = require('fs');
const translate = require('translate');

const apiKey = process.env.LIBRETRANSLATE_API_KEY;
if (!apiKey) {
  console.error('LIBRETRANSLATE_API_KEY is missing');
  process.exit(1);
}

translate.engine = 'libre';
translate.key = apiKey;
translate.from = 'en';
translate.url = process.env.LIBRETRANSLATE_URL || 'https://libretranslate.de/translate';

const templateFile = 'en.json';
const templateTranslation = JSON.parse(fs.readFileSync(templateFile, 'utf8'));

const excludedFiles = new Set([templateFile, 'package.json', 'package-lock.json']);
const otherFiles = fs
  .readdirSync('.')
  .filter((f) => f.endsWith('.json') && !f.endsWith('.backup') && !excludedFiles.has(f));

const neverAutoTranslate = {
  steamMobile: ['*'],
  steamChat: ['*'],
  root: ['*'],
  updatiumExportHyphenatedLowercase: ['*'],
  theme: ['de'],
  appId: ['de'],
  app: ['de'],
  apps: ['de', 'gl'],
  placeholder: ['pl'],
  importExport: ['fr'],
  url: ['fr', 'ca', 'de', 'gl', 'pt', 'pt-BR'],
  vivoAppStore: ['*'],
  coolApk: ['*'],
  updatiumImport: ['nl'],
  appLogs: ['nl'],
  apk: ['vi', 'ar', 'ca', 'de', 'es', 'gl'],
  minute: ['fr'],
  pseudoVersion: ['da'],
  tencentAppStore: ['*'],
};

function shouldSkipAutoTranslate(key, lang) {
  const rules = neverAutoTranslate[key];
  return Array.isArray(rules) && (rules.includes('*') || rules.includes(lang));
}

async function translateMissing() {
  let failures = 0;

  for (const file of otherFiles) {
    const lang = file.replace(/\.json$/, '');
    const translation = JSON.parse(fs.readFileSync(file, 'utf8'));
    let modified = false;

    for (const [key, value] of Object.entries(templateTranslation)) {
      if (!Object.prototype.hasOwnProperty.call(translation, key) || translation[key] === value) {
        if (shouldSkipAutoTranslate(key, lang)) {
          continue;
        }

        try {
          const translated = await translate(value, lang.slice(0, 2));
          translation[key] = translated;
          modified = true;
        } catch (err) {
          failures += 1;
          console.error(`Failed to translate '${key}' to '${lang}': ${err.message}`);
        }
      }
    }

    if (modified) {
      const tmpPath = `${file}.tmp`;
      fs.writeFileSync(tmpPath, JSON.stringify(translation, null, 4) + '\n', 'utf8');
      fs.renameSync(tmpPath, file);
      console.log(`Updated ${file}`);
    }
  }

  if (failures > 0) {
    process.exitCode = 1;
  }
}

translateMissing().catch((err) => {
  console.error(err);
  process.exit(1);
});
EOF
}

validate_translations() {
    echo "✅ Validating translation files..."

    shopt -s nullglob
    for file in ./*.json; do
        local base
        base=$(basename "$file")
        if [[ "$base" == "package.json" || "$base" == "package-lock.json" || "$base" == *.backup ]]; then
            continue
        fi

        if ! jq empty "$file" >/dev/null 2>&1; then
            echo "❌ $base has invalid JSON format" >&2
            jq . "$file" 2>&1 | head -n 10 >&2
            exit 1
        fi

        local duplicates
        duplicates=$(jq -r 'keys[]' "$file" | sort | uniq -d)
        if [ -n "$duplicates" ]; then
            echo "❌ Duplicate keys found in $base:" >&2
            printf '%s\n' "$duplicates" >&2
            exit 1
        fi

        echo "✅ $base is valid"
    done
    shopt -u nullglob
}

case "${1:-}" in
    -h|--help)
        show_help
        exit 0
        ;;
    -c|--check)
        check_missing
        ;;
    -u|--update)
        update_missing
        ;;
    -t|--translate)
        auto_translate
        ;;
    -v|--validate)
        validate_translations
        ;;
    -r|--remove-unused)
        remove_unused
        ;;
    "")
        if check_missing; then
            echo "✅ No action needed"
        else
            echo "🔄 Automatically adding missing keys..."
            update_missing
        fi
        ;;
    *)
        echo "❌ Unknown option: $1" >&2
        show_help
        exit 1
        ;;
esac