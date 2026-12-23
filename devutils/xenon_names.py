#!/usr/bin/env python3
"""
Xenon name pass: Helium's product name becomes Xenon in user-facing strings.

Runs on the Chromium tree AFTER Helium's own `name_substitution.py --sub` and
`i18n_apply.py`. Helium's step turned Chrome/Chromium into Helium (and
chrome:// into helium://) in .grd/.grdp messages and in the translated .xtb
files, and Helium's own strings and translations already say Helium. This
step renames the *browser* to Xenon and leaves the *services* (and the
project) as Helium:

    "Helium will proxy extension downloads"      -> "Xenon will proxy ..."
    "Allow connecting to Helium services"        -> unchanged
    "helium://settings"                          -> "xenon://settings"

helium-chromium is never edited: this script imports Helium's own
name_substitution / name_substitution_utils (message fingerprints, the XML
parser, the backup tarball, file discovery) and only adds the Xenon rules.

Per message, in the English source, every "Helium" is numbered in reading
order and marked product (rename) or kept (see KEEP_AFTER, KEEP_BEFORE).
Translations are renamed by index when their "Helium" count equals the
source's. Otherwise the translation keeps Helium's text (its id still moves to
the new fingerprint, so it still shows) and is listed in the report.

Fingerprints: a message whose text changed gets a new fingerprint (computed by
Helium's compute_fp), and its translations move to it, as in Helium's step.

Reversible: `--sub --backup-path X.tar` saves the original of every file it
changes; `--unsub --backup-path X.tar` restores them. Idempotent: running it
again on a processed tree changes nothing. The fingerprint map is kept in
`--state` (default: the backup path with .json), so `--xtb-only` can rename
translations that `i18n_apply.py` added later (`he translate`).

Usage (tree = Chromium source tree):
    xenon_names.py --sub   -t TREE [--backup-path X.tar] [--state X.json] [--report R.txt]
    xenon_names.py --sub   -t TREE --xtb-only --backup-path X.tar --state X.json
    xenon_names.py --unsub -t TREE --backup-path X.tar
"""

from concurrent.futures import ProcessPoolExecutor
from itertools import repeat
from pathlib import Path
import argparse
import copy
import json
import os
import re
import sys
import tarfile
import xml.etree.ElementTree as xml

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent


def _find_helium_utils():
    """helium-chromium/utils: --helium-utils, $XENON_HELIUM_UTILS or the submodule."""
    for cand in (os.environ.get('XENON_HELIUM_UTILS'),
                 ROOT / 'helium' / 'helium-chromium' / 'utils'):
        if cand and (Path(cand) / 'name_substitution_utils.py').exists():
            return str(cand)
    return None


for _i, _arg in enumerate(sys.argv):
    if _arg == '--helium-utils' and _i + 1 < len(sys.argv):
        os.environ['XENON_HELIUM_UTILS'] = sys.argv[_i + 1]
_utils = _find_helium_utils()
if not _utils:
    sys.exit('xenon_names: helium-chromium/utils not found (use --helium-utils)')
if _utils not in sys.path:
    sys.path.insert(0, _utils)

import name_substitution as helium_sub  # pylint: disable=wrong-import-position,import-error
import name_substitution_utils as util  # pylint: disable=wrong-import-position,import-error

HELIUM = re.compile(r'(?<!\w)Helium(?!\w)')
SCHEME = re.compile(r'\bhelium://')

# "Helium" stays Helium when it names the services, the servers or the project:
#   "Helium services", "Helium's services", "Helium servers", "Helium-based",
#   "Helium partner", "The Helium Projects", "The Helium Authors".
KEEP_AFTER = re.compile(
    r"(?:['\u2019]s)?(?: (?:services?|servers?|partners?|projects?|authors?)(?!\w)|-based)",
    re.IGNORECASE)
# "support the development of Helium" points at the project.
KEEP_BEFORE = re.compile(r'development of $')

# French and Catalan "d'Helium" -> "de Xenon" (the apostrophe cannot stay before X).
# Any other elision ("l'Helium", "dell'Helium", ...) is left to the translator: the
# translation keeps Helium's text and is listed in the report.
ELISION = re.compile(r"(?<!\w)(\w{1,4})['\u2019]$")
ELISION_DE = {'fr': ('d',), 'ca': ('d',)}

# Messages where every "Helium" is renamed, KEEP_* or not: the product's own
# copyright line, "The Helium Authors" -> "The Xenon Authors". Helium is credited
# in the About page text (patches/xenon/xenon-about.patch).
RENAME_ALL = {'IDS_ABOUT_VERSION_COMPANY_NAME', 'IDS_ABOUT_VERSION_COPYRIGHT'}

# Messages whose English text is not a plain rename. Text is the owner's wording
# (welcome lab, PrivacyPicker.mm). `old` guards against Helium changing the string.
OVERRIDES = {
    'IDS_HELIUM_ONBOARDING_SERVICES_TITLE': (
        'Helium services',
        'Helium-based services'),
    'IDS_HELIUM_ONBOARDING_SERVICES_CONNECTION_DESC': (
        'Helium services provide additional functionality, such as: extension downloads, '
        'native !bangs, filter list updates, and browser updates. When disabled, none of '
        'these features will work, but Helium will not make any web requests.',
        'Xenon will use Helium services to provide additional functionality, such as: '
        'extension downloads, native !bangs, filter list updates, and browser updates. When '
        'disabled, none of these features will work, but Xenon will not make any web requests.'),
    'IDS_HELIUM_ONBOARDING_SERVICES_INSTANCE_DESC': (
        'You can host your own instance of Helium services and use it in your browser instead '
        'of the pre-hosted server. If you have one, you can set it in Helium settings.',
        'You can host your own instance of Helium services and use it in Xenon instead of the '
        'pre-hosted server. If you have one, you can set it in Xenon settings.'),
}


def norm(text):
    """Whitespace-normalised text, for comparing messages."""
    return re.sub(r'\s+', ' ', text).strip()


def is_product(text, match):
    """True when this "Helium" is the browser (renamed), False when it is kept."""
    if KEEP_AFTER.match(text, match.end()):
        return False
    if KEEP_BEFORE.search(text[:match.start()]):
        return False
    return True


def segments(msg):
    """
    (element, 'text'|'tail') pairs of a <message> or <translation> that count for the
    fingerprint and the translation: the message's own text and the text after each
    <ph>. Text inside a <ph> (examples, placeholders) is not part of it.
    """
    yield msg, 'text'
    for child in msg:
        yield child, 'tail'


def ph_texts(msg):
    """(element, attr) pairs of the text inside the <ph> children (not fingerprinted)."""
    for child in msg:
        for node in child.iter():
            if node.text:
                yield node, 'text'
            if node is not child and node.tail:
                yield node, 'tail'


def classify(msg):
    """Product flags of the numbered "Helium" in a message, in reading order."""
    flags = []
    for elem, attr in segments(msg):
        text = getattr(elem, attr)
        for match in HELIUM.finditer(text or ''):
            flags.append(is_product(text, match))
    return flags


def rename_text(text, flags, pos, lang=None):
    """
    Renames the flagged "Helium" in text. `pos` is the index of its first numbered
    occurrence in `flags`. Returns (new text, occurrences used, ok); ok is False when
    an occurrence needs grammar help this script does not give (nothing is changed).
    """
    out, last, used = [], 0, 0
    for match in HELIUM.finditer(text):
        product = flags[pos + used]
        used += 1
        if not product:
            continue
        before = text[last:match.start()]
        elision = ELISION.search(text[:match.start()])
        if elision and lang is not None:
            if lang in ELISION_DE and elision.group(1).lower() in ELISION_DE[lang]:
                cut = elision.start(1) - last
                letter = elision.group(1)
                before = before[:cut] + letter + 'e '
            else:
                return text, used, False
        out.append(before)
        out.append('Xenon')
        last = match.end()
    out.append(text[last:])
    return ''.join(out), used, True


def rename_scheme(text):
    """helium:// -> xenon://"""
    return SCHEME.sub('xenon://', text)


# ----------------------------------------------------------------------------
# .grd / .grdp
# ----------------------------------------------------------------------------

def rewrite_message(message, name):
    """
    Renames the product in a source <message> in place.
    Returns (flags, changed, note). flags are the product flags of the original text.
    """
    flags = classify(message)
    if name in RENAME_ALL:
        flags = [True] * len(flags)
    note = None
    override = OVERRIDES.get(name)
    if override:
        old, new = override
        plain = len(message) == 0
        if plain and norm(message.text or '') == old:
            text = message.text
            lead = text[:len(text) - len(text.lstrip())]
            trail = text[len(text.rstrip()):]
            message.text = lead + new + trail
            return flags, True, None
        note = 'override skipped (message text changed upstream), rule used'

    pos = 0
    changed = False
    for elem, attr in segments(message):
        text = getattr(elem, attr)
        if not text:
            continue
        new, used, _ = rename_text(text, flags, pos)
        pos += used
        new = rename_scheme(new)
        if new != text:
            setattr(elem, attr, new)
            changed = True
    for elem, attr in ph_texts(message):
        text = getattr(elem, attr)
        new = rename_scheme(HELIUM.sub(
            lambda m, t=text: 'Xenon' if is_product(t, m) else m.group(0), text))
        if new != text:
            setattr(elem, attr, new)
            changed = True
    return flags, changed, note


def process_grit_file(path, tree, dry_run):
    """Rename one .grd/.grdp and return its fingerprint changes and original text."""
    arcname = str(path.relative_to(tree))
    original = path.read_text(encoding='utf-8')
    if 'Helium' not in original and 'helium://' not in original:
        return {'arcname': arcname, 'changed': {}, 'unchanged': [], 'kept': [], 'notes': [],
                'original': None}

    text = original.replace('&#36;', '!!dollar-sign-literal!!')
    root = xml.fromstring(text, util.get_parser())
    changed, unchanged, kept, notes = {}, [], [], []
    for message in root.findall('.//message'):
        name = message.get('name', '')
        old_fp = util.compute_fp(message)
        flags, did, note = rewrite_message(message, name)
        if note:
            notes.append((name, note))
        if not did:
            unchanged.append(old_fp)
            if flags:
                kept.append((name, len(flags)))
            continue
        new_fp = util.compute_fp(message)
        if new_fp == old_fp:
            unchanged.append(old_fp)
            continue
        changed[old_fp] = {'new': new_fp, 'flags': flags, 'names': [name]}
        if not all(flags) and flags:
            kept.append((name, len(flags) - sum(flags)))

    if not changed:
        return {'arcname': arcname, 'changed': {}, 'unchanged': unchanged, 'kept': kept,
                'notes': notes, 'original': None}

    out = xml.tostring(root, encoding='unicode',
                       xml_declaration=original.startswith('<?xml'))
    out = out.replace('!!dollar-sign-literal!!', '&#36;')
    if not dry_run:
        path.write_text(out, encoding='utf-8')
    print(f'Xenon names in {arcname}')
    return {'arcname': arcname, 'changed': changed, 'unchanged': unchanged, 'kept': kept,
            'notes': notes, 'original': original}


# ----------------------------------------------------------------------------
# .xtb
# ----------------------------------------------------------------------------

def init_xtb(fp_map):
    # Spawned workers receive the shared lookup once, not with every batch.
    global _fingerprints
    _fingerprints = fp_map


def process_xtb_file(path, tree, dry_run):
    """Move translations to their new fingerprints and rename the product."""
    fp_map = _fingerprints
    arcname = str(path.relative_to(tree))
    original = path.read_text(encoding='utf-8')
    ids = re.finditer(r'<translation id="(-?\d+)"', original)
    if not any(match[1] in fp_map for match in ids):
        return None

    text = original.replace('&#36;', '!!dollar-sign-literal!!')
    root = xml.fromstring(text, util.get_parser())
    lang = root.get('lang')
    left = []  # translations that kept Helium's text
    ops = []   # (source element, target element, new id)
    for translation in root.findall('.//translation'):
        old_id = translation.get('id')
        entry = fp_map.get(old_id)
        if not entry:
            continue
        flags = entry['flags']
        count = sum(len(HELIUM.findall(getattr(e, a) or '')) for e, a in segments(translation))
        target = translation if not entry.get('keep_old') else copy.deepcopy(translation)
        reason = None
        if count != len(flags) and flags and all(flags):
            # Nothing in the source is kept: every "Helium" in the translation is the
            # browser (plural forms and the like change the count), so rename them all.
            flags = [True] * count
        if count == 0:
            pass  # transliterated or reworded: no Latin "Helium" to rename
        elif count != len(flags):
            reason = f'{count} "Helium" in the translation, {len(flags)} in the source'
        elif any(flags):
            pos, edits, ok = 0, [], True
            for elem, attr in segments(target):
                seg = getattr(elem, attr)
                if not seg:
                    continue
                new, used, good = rename_text(seg, flags, pos, lang)
                pos += used
                ok &= good
                edits.append((elem, attr, new))
            if ok:
                for elem, attr, new in edits:
                    setattr(elem, attr, new)
            else:
                reason = 'elision before "Helium" (needs a translator)'
        for elem, attr in list(segments(target)) + list(ph_texts(target)):
            seg = getattr(elem, attr)
            if seg and SCHEME.search(seg):
                setattr(elem, attr, rename_scheme(seg))
        if reason:
            left.append((lang, old_id, entry['names'][0], reason))
        ops.append((translation, target, entry['new']))

    # Apply. A translation already living at a new id is replaced (the fresh one wins).
    moving = {id(src) for src, _, _ in ops}
    new_ids = {}
    for src, target, new_id in ops:
        new_ids.setdefault(new_id, (src, target))
    for elem in list(root):
        if elem.tag == 'translation' and elem.get('id') in new_ids and id(elem) not in moving:
            root.remove(elem)
    seen = set()
    for src, target, new_id in ops:
        if (src, target) != new_ids[new_id]:
            if target is src:
                root.remove(src)
            continue
        target.set('id', new_id)
        if target is not src:
            target.tail = src.tail
            root.insert(list(root).index(src) + 1, target)
    for translation in root.findall('.//translation'):
        util.dedup_translations_in_place(translation, seen)

    out = xml.tostring(root, encoding='unicode',
                       xml_declaration=original.startswith('<?xml'))
    out = out.replace('!!dollar-sign-literal!!', '&#36;')
    if not dry_run and out != original:
        path.write_text(out, encoding='utf-8')
    return {'arcname': arcname, 'original': original, 'left': left}


# ----------------------------------------------------------------------------
# driver
# ----------------------------------------------------------------------------

def read_backup(tarpath):
    """The saved originals of an existing backup tarball, as {arcname: text}."""
    saved = {}
    if tarpath and tarpath.exists():
        with tarfile.open(str(tarpath), 'r:gz') as tar:
            for member in tar.getmembers():
                saved[member.name] = tar.extractfile(member).read().decode('utf-8')
    return saved


def write_report(path, notes, kept, left, overrides_applied, state):
    lines = ['Xenon name pass report', '']
    lines.append('Overrides applied (English text set to the owner wording):')
    lines += [f'  {n}' for n in sorted(overrides_applied)] or ['  none']
    if notes:
        lines += ['', 'Notes:'] + [f'  {n}: {note}' for n, note in sorted(set(notes))]
    lines += ['', f'Messages with "Helium" kept (services/project), {len(kept)}:']
    lines += [f'  {n} ({c} kept)' for n, c in sorted(set(kept))]
    lines += ['', f'Translations left with Helium\'s text, {len(left)} '
              '(the id still moved, so the translation shows):']
    lines += [f'  {lang}  {name}  id={old_id}: {reason}'
              for lang, old_id, name, reason in sorted(left, key=lambda x: (x[2], x[0] or ''))]
    Path(path).write_text('\n'.join(lines) + '\n', encoding='utf-8')


def run_sub(tree, tarpath, state_path, report_path, workers, dry_run, xtb_only):
    util.add_grit_to_path(tree)
    fp_map = {}
    if state_path and state_path.exists():
        fp_map = json.loads(state_path.read_text(encoding='utf-8'))
    if xtb_only and not fp_map:
        raise ValueError('--xtb-only needs a --state file from an earlier --sub')

    saved = read_backup(tarpath)
    notes, kept = [], []
    extensions = ['xtb'] if xtb_only else ['grd', 'grdp', 'xtb']
    files, translations = [], []
    for path in helium_sub.get_substitutable_files(tree, extensions):
        (translations if path.suffix.lower() == '.xtb' else files).append(path)

    if not xtb_only:
        print(f'Found {len(files)} .grd files to process')
        unchanged = set()
        with ProcessPoolExecutor(max_workers=workers) as pool:
            results = pool.map(process_grit_file, files, repeat(tree), repeat(dry_run), chunksize=8)
            for res in results:
                unchanged.update(res['unchanged'])
                notes += res['notes']
                kept += res['kept']
                if res['original'] is not None:
                    saved.setdefault(res['arcname'], res['original'])
                for old, entry in res['changed'].items():
                    if old in fp_map and fp_map[old]['new'] != entry['new']:
                        notes.append((entry['names'][0], f'two new fingerprints for {old}'))
                    if old in fp_map:
                        fp_map[old]['names'] = sorted(set(fp_map[old]['names'] + entry['names']))
                    else:
                        fp_map[old] = entry
        # An old fingerprint some message still uses keeps its translation too.
        for old, entry in fp_map.items():
            if old in unchanged:
                entry['keep_old'] = True

    left = []
    if fp_map:
        print(f'Found {len(translations)} .xtb files to process')
        count = 0
        with ProcessPoolExecutor(max_workers=workers, initializer=init_xtb, initargs=(fp_map,)) as pool:
            for res in pool.map(process_xtb_file, translations, repeat(tree), repeat(dry_run), chunksize=8):
                if res:
                    count += 1
                    saved.setdefault(res['arcname'], res['original'])
                    left += res['left']
        print(f'Renamed translations in {count} .xtb files, '
              f"{len(left)} translations keep Helium's text")

    if not dry_run:
        if state_path:
            state_path.write_text(json.dumps(fp_map), encoding='utf-8')
        helium_sub.maybe_make_tarball(tarpath, saved.items())
        if report_path:
            names = {name for entry in fp_map.values() for name in entry['names']}
            write_report(report_path, notes, kept, left, names.intersection(OVERRIDES), fp_map)
    print(f'Modified {len(saved)} files')


def self_check():
    """Rule sanity, like name_substitution.replacement_sanity."""
    def run(text, lang=None):
        flags = [is_product(text, m) for m in HELIUM.finditer(text)]
        return rename_scheme(rename_text(text, flags, 0, lang)[0])

    cases = [
        ('Helium will proxy', 'Xenon will proxy'),
        ('Allow connecting to Helium services', 'Allow connecting to Helium services'),
        ("Helium's services and Helium's V8", "Helium's services and Xenon's V8"),
        ('Helium-based services', 'Helium-based services'),
        ('Helium Partner', 'Helium Partner'),
        ('The Helium Authors', 'The Helium Authors'),
        ('support the development of Helium', 'support the development of Helium'),
        ('Set Helium as default: helium://settings', 'Set Xenon as default: xenon://settings'),
    ]
    for source, expected in cases:
        got = run(source)
        assert got == expected, f'sanity: {got!r} != {expected!r}'
    assert run("paramètres d'Helium", 'fr') == 'paramètres de Xenon'
    assert run("paramètres de l'Helium", 'fr') == "paramètres de l'Helium"
    assert rename_text("l'Helium", [True], 0, 'fr')[2] is False


def parse_args():
    parser = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument('--sub', action='store_true')
    group.add_argument('--unsub', action='store_true')
    parser.add_argument('-t', metavar='source_tree', type=Path, required=True)
    parser.add_argument('--backup-path', metavar='<tarball-path>', type=Path)
    parser.add_argument('--state', metavar='<json-path>', type=Path,
                        help='fingerprint map (default: backup path with .json)')
    parser.add_argument('--report', metavar='<text-path>', type=Path)
    parser.add_argument('--xtb-only', action='store_true',
                        help='only translations, from the saved map (after i18n_apply)')
    parser.add_argument('--dry-run', action='store_true')
    parser.add_argument('--workers', type=int, default=min(4, os.cpu_count() or 1))
    parser.add_argument('--helium-utils', help='helium-chromium/utils (default: the submodule)')
    args = parser.parse_args()
    if args.unsub and not args.backup_path:
        parser.error('--unsub needs --backup-path')
    if args.state is None and args.backup_path:
        args.state = args.backup_path.with_suffix('.json')
    return args


def main():
    self_check()
    args = parse_args()
    tree = args.t
    if not (tree / 'OWNERS').exists():
        raise ValueError('wrong src directory')
    if args.sub:
        if args.backup_path and args.backup_path.exists() and not args.xtb_only:
            raise FileExistsError('unsub tarball already exists, aborting')
        run_sub(tree, args.backup_path, args.state, args.report, args.workers,
                args.dry_run, args.xtb_only)
    elif not args.dry_run:
        helium_sub.do_unsubstitution(tree, args.backup_path)
        if args.state and args.state.exists():
            args.state.unlink()


if __name__ == '__main__':
    main()
