// Injected by the Otter Android app into the ttyd page. ttyd exposes its xterm.js
// Terminal as `window.term`; keys from the app's extra-key row are written with
// term.input(), and a sticky Ctrl/Alt is applied to the next character typed on the
// soft keyboard by wrapping xterm's data pipeline. On non-ttyd pages (e.g.
// code-server) every call returns false and the app falls back to native key events.
(function () {
    'use strict';
    if (window.__otter) {
        return 'ready';
    }

    var state = { ctrl: false, alt: false, patchedTerm: null };
    var ARROWS = { up: 'A', down: 'B', right: 'C', left: 'D' };
    var KEYS = {
        esc: '\x1b',
        tab: '\t',
        home: '\x1b[H',
        end: '\x1b[F',
        pgup: '\x1b[5~',
        pgdn: '\x1b[6~'
    };

    function notify() {
        try {
            if (window.OtterAndroid) {
                window.OtterAndroid.onModifiers(state.ctrl, state.alt);
            }
        } catch (e) {
            // The native bridge is optional.
        }
    }

    function clearModifiers() {
        if (state.ctrl || state.alt) {
            state.ctrl = false;
            state.alt = false;
            notify();
        }
    }

    function getTerm() {
        var t = window.term;
        return t && typeof t.input === 'function' ? t : null;
    }

    // Apply armed modifiers to a single typed character.
    function withModifiers(data) {
        if ((!state.ctrl && !state.alt) || typeof data !== 'string' || data.length !== 1) {
            return data;
        }
        var out = data;
        if (state.ctrl) {
            var code = data.toUpperCase().charCodeAt(0);
            if (code >= 64 && code <= 95) {
                out = String.fromCharCode(code - 64);
            } else if (data === ' ') {
                out = '\x00';
            } else if (data === '?') {
                out = '\x7f';
            }
        }
        if (state.alt) {
            out = '\x1b' + out;
        }
        clearModifiers();
        return out;
    }

    function patch(t) {
        if (state.patchedTerm === t) {
            return;
        }
        var core = t._core && t._core.coreService;
        if (core && typeof core.triggerDataEvent === 'function') {
            var original = core.triggerDataEvent;
            core.triggerDataEvent = function (data, wasUserInput) {
                return original.call(core, withModifiers(data), wasUserInput);
            };
        }
        state.patchedTerm = t;
    }

    function setFontSize(t, size) {
        if (!t.options) {
            return false;
        }
        t.options.fontSize = Math.max(8, Math.min(32, size));
        if (typeof t.fit === 'function') {
            t.fit();
        }
        return t.options.fontSize;
    }

    window.__otter = {
        isTerminal: function () {
            var t = getTerm();
            if (t) {
                patch(t);
            }
            return !!t;
        },

        key: function (name) {
            var t = getTerm();
            if (!t) {
                return false;
            }
            patch(t);
            var seq;
            if (ARROWS[name]) {
                var mod = 1 + (state.alt ? 2 : 0) + (state.ctrl ? 4 : 0);
                if (mod > 1) {
                    seq = '\x1b[1;' + mod + ARROWS[name];
                } else {
                    var app = t.modes && t.modes.applicationCursorKeysMode;
                    seq = (app ? '\x1bO' : '\x1b[') + ARROWS[name];
                }
            } else if (KEYS[name]) {
                seq = (state.alt ? '\x1b' : '') + KEYS[name];
            } else {
                return false;
            }
            clearModifiers();
            t.input(seq, true);
            return true;
        },

        text: function (chars) {
            var t = getTerm();
            if (!t) {
                return false;
            }
            patch(t);
            t.input(chars, true);
            return true;
        },

        setModifiers: function (ctrl, alt) {
            state.ctrl = !!ctrl;
            state.alt = !!alt;
            var t = getTerm();
            if (t) {
                patch(t);
            }
            return !!t;
        },

        adjustFontSize: function (delta) {
            var t = getTerm();
            return t ? setFontSize(t, (t.options.fontSize || 13) + delta) : false;
        },

        setFontSize: function (size) {
            var t = getTerm();
            return t ? setFontSize(t, size) : false;
        }
    };
    return 'ready';
})();
