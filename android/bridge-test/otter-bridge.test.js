// Unit tests for app/src/main/assets/otter-bridge.js. Run with: node --test android/bridge-test/otter-bridge.test.js
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const SCRIPT = fs.readFileSync(
    path.join(__dirname, '..', 'app', 'src', 'main', 'assets', 'otter-bridge.js'),
    'utf8',
);

// Mimics the parts of xterm.js the bridge relies on: public input() routes through
// _core.coreService.triggerDataEvent, which is also where keyboard input arrives.
function fakeTerm() {
    const sent = [];
    const coreService = {
        triggerDataEvent(data) {
            sent.push(data);
        },
    };
    const term = {
        sent,
        modes: { applicationCursorKeysMode: false },
        options: { fontSize: 13 },
        fitted: 0,
        _core: { coreService },
        input(data, wasUserInput) {
            coreService.triggerDataEvent(data, wasUserInput);
        },
        fit() {
            this.fitted += 1;
        },
        // What the soft keyboard does: data enters via the core service directly.
        type(data) {
            coreService.triggerDataEvent(data, true);
        },
    };
    return term;
}

function load(term) {
    const modifierEvents = [];
    const window = {
        term,
        OtterAndroid: { onModifiers: (ctrl, alt) => modifierEvents.push([ctrl, alt]) },
    };
    const result = vm.runInNewContext(SCRIPT, { window });
    return { otter: window.__otter, modifierEvents, result, window };
}

test('reports ready and is idempotent', () => {
    const { window, result } = load(fakeTerm());
    assert.equal(result, 'ready');
    const first = window.__otter;
    assert.equal(vm.runInNewContext(SCRIPT, { window }), 'ready');
    assert.equal(window.__otter, first);
});

test('named keys send the right escape sequences', () => {
    const term = fakeTerm();
    const { otter } = load(term);
    for (const name of ['esc', 'tab', 'home', 'end', 'pgup', 'pgdn', 'up', 'down', 'right', 'left']) {
        assert.equal(otter.key(name), true, name);
    }
    assert.deepEqual(term.sent, [
        '\x1b', '\t', '\x1b[H', '\x1b[F', '\x1b[5~', '\x1b[6~',
        '\x1b[A', '\x1b[B', '\x1b[C', '\x1b[D',
    ]);
    assert.equal(otter.key('nope'), false);
});

test('arrows follow application cursor mode (e.g. inside vim)', () => {
    const term = fakeTerm();
    term.modes.applicationCursorKeysMode = true;
    const { otter } = load(term);
    otter.key('up');
    assert.deepEqual(term.sent, ['\x1bOA']);
});

test('sticky Ctrl applies to the next soft-keyboard character only', () => {
    const term = fakeTerm();
    const { otter, modifierEvents } = load(term);
    otter.setModifiers(true, false);
    term.type('c');
    term.type('c');
    assert.deepEqual(term.sent, ['\x03', 'c']);
    assert.deepEqual(modifierEvents.at(-1), [false, false], 'app is told to un-highlight Ctrl');
});

test('Ctrl handles space and ?, and Alt prefixes ESC', () => {
    const term = fakeTerm();
    const { otter } = load(term);
    otter.setModifiers(true, false);
    term.type(' ');
    otter.setModifiers(true, false);
    term.type('?');
    otter.setModifiers(false, true);
    term.type('b');
    otter.setModifiers(true, true);
    term.type('x');
    assert.deepEqual(term.sent, ['\x00', '\x7f', '\x1bb', '\x1b\x18']);
});

test('modifiers do not alter pasted (multi-character) input', () => {
    const term = fakeTerm();
    const { otter } = load(term);
    otter.setModifiers(true, false);
    term.type('ls -la');
    term.type('d');
    assert.deepEqual(term.sent, ['ls -la', '\x04']);
});

test('modified arrows use xterm modifier encoding and clear the modifier', () => {
    const term = fakeTerm();
    const { otter } = load(term);
    otter.setModifiers(true, false);
    otter.key('left');
    otter.setModifiers(false, true);
    otter.key('right');
    otter.key('up');
    assert.deepEqual(term.sent, ['\x1b[1;5D', '\x1b[1;3C', '\x1b[A']);
});

test('text keys are typed and consume a modifier', () => {
    const term = fakeTerm();
    const { otter } = load(term);
    assert.equal(otter.text('|'), true);
    otter.setModifiers(false, true);
    otter.text('/');
    assert.deepEqual(term.sent, ['|', '\x1b/']);
});

test('font size is clamped and refits the terminal', () => {
    const term = fakeTerm();
    const { otter } = load(term);
    assert.equal(otter.adjustFontSize(2), 15);
    assert.equal(otter.setFontSize(100), 32);
    assert.equal(otter.setFontSize(1), 8);
    assert.equal(term.fitted, 3);
});

test('on non-ttyd pages every call reports false so the app falls back', () => {
    const { otter } = load(undefined);
    assert.equal(otter.isTerminal(), false);
    assert.equal(otter.key('esc'), false);
    assert.equal(otter.text('|'), false);
    assert.equal(otter.setModifiers(true, false), false);
    assert.equal(otter.adjustFontSize(1), false);
});

test('a terminal created after injection is patched on first use', () => {
    const { otter, window } = load(undefined);
    const term = fakeTerm();
    window.term = term;
    otter.setModifiers(true, false);
    term.type('z');
    assert.deepEqual(term.sent, ['\x1a']);
});
