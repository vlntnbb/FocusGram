(() => {
    if (!['instagram.com','www.instagram.com'].includes(location.hostname)) return;
    let protectedIDs = new Set(__LOCKED_THREADS__);
    const style = document.createElement('style');
    style.textContent = '[data-fg-private]{position:relative!important;color:transparent!important;overflow:hidden!important}' +
        '[data-fg-private] *{visibility:hidden!important}' +
        '[data-fg-private]::after{content:"🔒  Закрытый чат";position:absolute;inset:0;display:flex;align-items:center;padding:0 12px;color:#8f9e99;background:Canvas;font-size:15px}';
    const old = new Map();
    function restore(link) {
        const original = old.get(link);
        link.removeAttribute('data-fg-private');
        if (original == null) link.removeAttribute('aria-label');
        else link.setAttribute('aria-label',original);
        old.delete(link);
    }
    function sync() {
        const direct = /^\/direct(\/|$)/.test(location.pathname);
        if (!direct || !protectedIDs.size) {
            for (const link of old.keys()) restore(link);
            style.remove();
            return;
        }
        if (!style.isConnected && document.documentElement) document.documentElement.append(style);
        const live = new Set();
        for (const link of document.querySelectorAll('a[href*="/direct/t/"],[role="listitem"][data-thread-id]')) {
            const id = link.pathname?.match(/^\/direct\/t\/([^/]+)/)?.[1] || link.dataset.threadId;
            if (!protectedIDs.has(id)) continue;
            const row = link.closest('li,[role="listitem"]') || link;
            live.add(row);
            if (!old.has(row)) old.set(row, row.getAttribute('aria-label'));
            row.setAttribute('data-fg-private','');
            row.setAttribute('aria-label','Закрытый чат');
        }
        for (const row of old.keys()) if (!live.has(row)) restore(row);
    }
    window.focusGramLocks = ids => { protectedIDs = new Set(ids); sync(); };
    window.focusGramThread = () => {
        if (!/^\/direct(\/inbox)?\/?$/.test(location.pathname)) return '';
        const panel = document.querySelector('[data-current-thread-id],main [role="log"][data-thread-id]');
        return panel?.dataset.currentThreadId || panel?.dataset.threadId ||
            document.querySelector('a[aria-current="page"][href*="/direct/t/"]')?.pathname.split('/')[3] || '';
    };
    new MutationObserver(() => { if (protectedIDs.size || old.size) sync(); })
        .observe(document,{subtree:true,childList:true,attributes:true,attributeFilter:['href','data-thread-id']});
    sync();
    setInterval(() => { if (protectedIDs.size || old.size) sync(); }, 500);
})();
