(() => {
    'use strict';
    if (!['https://instagram.com','https://www.instagram.com'].includes(location.origin)) return;
    const bridge = window.webkit?.messageHandlers?.directDraft;
    if (!bridge) return;

    function thread() {
        const path = location.pathname;
        const id = /^\/direct\/t\/([\w-]{1,80})\/?$/.exec(path)?.[1];
        if (id) return id;
        if (/^\/direct(?:\/inbox)?\/?$/.test(path)) return window.focusGramThread?.() || '';
        return '';
    }

    // Only the profile shortcut in Instagram's own navigation, never the chat recipient.
    function account() {
        for (const link of document.querySelectorAll('nav a[href], [role="navigation"] a[href], a[aria-label="Profile"], a[aria-label="Профиль"]')) {
            if (link.origin !== location.origin || !/^\/[\w.]{1,30}\/?$/.test(link.pathname)) continue;
            if (/^(profile|профиль)$/i.test(link.getAttribute('aria-label')) ||
                link.querySelector('img,[aria-label="Profile"],[aria-label="Профиль"]')) {
                return link.pathname.split('/')[1].toLowerCase();
            }
        }
        return '';
    }

    function composer(node) {
        if (!(node instanceof Element) || !thread()) return null;
        const el = node.closest('textarea,[contenteditable="true"],[contenteditable="plaintext-only"]');
        if (!el || el.matches(':disabled,[readonly],[aria-disabled="true"]') ||
            el.closest('[hidden],[inert],[aria-hidden="true"],[role="search"],[role="dialog"],[data-fg-private],header,nav,aside,article') ||
            el.closest('form')?.querySelector('input[type="password"]')) return null;
        const hint = ['aria-label','placeholder','aria-placeholder','data-placeholder','name'].map(k => el.getAttribute(k)).join(' ');
        if (/search|comment|caption|password|email|code|поиск|коммент|подпись|парол|код/i.test(hint)) return null;
        if (!/message|reply|сообщени|ответ/i.test(hint) &&
            !el.matches('[data-lexical-editor="true"],[role="textbox"][contenteditable],textarea[dir="auto"]')) return null;
        return el.getClientRects().length && getComputedStyle(el).visibility === 'visible' ? el : null;
    }

    const read = el => {
        if (el instanceof HTMLTextAreaElement) return el.value;
        // innerText inserts two newlines between paragraphs, including Lexical's <p> blocks.
        const blocks = Array.from(el.childNodes);
        const text = blocks.every(node => node.nodeName === 'P')
            ? blocks.map(node => node.innerText === '\n' ? '' : node.innerText).join('\n')
            : el.innerText;
        return text.replace(/[\n\u200b]/g, '') ? text.replace(/\r\n?/g, '\n') : '';
    };
    let current;
    let restoring = false;
    function same(draft) {
        return current === draft && draft.el.isConnected && draft.id === thread() && draft.owner === account();
    }

    function edit(draft, text) {
        draft.changed = true;
        if (text === draft.saved) return;
        draft.saved = text;
        bridge.postMessage({thread: draft.id, account: draft.owner, edit: text}).catch(() => {});
    }

    function insert(el, text) {
        const notify = () => el.dispatchEvent(new InputEvent('input', {
            bubbles: true, inputType: 'insertText', data: text
        }));
        restoring = true;
        try {
            if (el instanceof HTMLTextAreaElement) {
                // Use the native setter so controlled inputs also see the change.
                Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype,'value').set.call(el, text);
                el.setSelectionRange(text.length, text.length);
                notify();
            } else {
                const selection = getSelection();
                selection.selectAllChildren(el);
                // WebKit's editing path updates the site's rich text editor and undo stack.
                for (const [index, line] of text.split('\n').entries()) {
                    if (index) document.execCommand('insertLineBreak');
                    if (line) document.execCommand('insertText', false, line);
                }
                if (!read(el) && el.isConnected && document.activeElement === el) {
                    el.textContent = text;
                    selection.selectAllChildren(el);
                    selection.collapseToEnd();
                    notify();
                }
            }
        } finally { restoring = false; }
    }

    // Restore on focus so opening a chat never raises the keyboard or replaces a site draft.
    document.addEventListener('focusin', async event => {
        const el = composer(event.target);
        if (!el) return;
        if (current?.el === el && current.sending && same(current) && !read(el)) {
            edit(current, '');
            return;
        }
        const draft = current = {el, id: thread(), owner: account()};
        if (read(el)) return;
        const text = await bridge.postMessage({thread: draft.id, account: draft.owner}).catch(() => null);
        if (!text || draft.changed || !same(draft) || document.activeElement !== el ||
            composer(el) !== el || read(el)) return;
        draft.saved = text;
        insert(el, text);
    }, true);

    document.addEventListener('input', event => {
        if (restoring || !event.isTrusted) return;
        const el = composer(event.target);
        if (!el || el !== document.activeElement) return;
        if (!current || current.el !== el || !same(current)) current = {el, id: thread(), owner: account()};
        edit(current, read(el));
    }, true);

    // React can clear the field after Send without firing another input event.
    // A failed send, loss of focus or unmount alone must never delete the draft.
    function sending() {
        const draft = current;
        if (!draft || !same(draft) || !read(draft.el)) return;
        draft.sending = true;
        const saved = draft.saved;
        const check = () => {
            if (!same(draft) || draft.saved !== saved || !composer(draft.el)) return;
            if (!read(draft.el)) edit(draft, '');
        };
        queueMicrotask(check);
        for (const delay of [0, 100, 400, 1200, 3000]) setTimeout(check, delay);
        setTimeout(() => { draft.sending = false; }, 3000);
    }
    document.addEventListener('click', event => {
        if (!current || !thread()) return;
        const button = event.target.closest?.('button,[role="button"],input[type="submit"]');
        if (!button) return;
        const label = button.getAttribute('aria-label') || button.querySelector('[aria-label]')?.getAttribute('aria-label') ||
            button.value || button.textContent;
        if (/^(send|send message|отправить|отправить сообщение)$/i.test(label.trim())) sending();
    }, true);
    document.addEventListener('keydown', event => {
        if (event.key === 'Enter' && !event.shiftKey && !event.isComposing && event.target === current?.el) sending();
    }, true);
    document.addEventListener('beforeinput', event => {
        const draft = current;
        if (restoring || !event.isTrusted || !draft || event.target !== draft.el || !same(draft)) return;
        if (event.inputType === 'insertParagraph') sending();
        // Controlled editors can handle beforeinput themselves, suppressing the input event.
        const previous = read(draft.el);
        requestAnimationFrame(() => {
            if (!same(draft) || document.activeElement !== draft.el) return;
            const text = read(draft.el);
            if (text !== previous) edit(draft, text);
        });
    }, true);
    document.addEventListener('submit', event => {
        if (current && event.target.contains(current.el)) sending();
    }, true);
})();
