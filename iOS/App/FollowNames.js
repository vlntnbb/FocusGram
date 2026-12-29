(() => {
    if (!['instagram.com', 'www.instagram.com'].includes(location.hostname)) return;
    const enabled = __TRACK_NAMES__;
    let route = '';
    const names = new Set();

    function collect() {
        const path = location.pathname.toLowerCase();
        if (path !== route) {
            route = path;
            names.clear();
        }
        if (!/^\/[\w.]{1,30}\/(following|followers)\/?$/.test(path)) return;
        const list = document.querySelector('[role="dialog"]') || document.querySelector('main');
        if (!list || list.querySelector('input[type="search"]')?.value) return;
        for (const link of list.querySelectorAll('a[href]')) {
            if (link.closest('header,nav,footer,aside,[data-testid="suggested-users"]') || !link.getClientRects().length) continue;
            const name = link.pathname.split('/')[1]?.toLowerCase();
            if (link.origin !== location.origin || !/^\/[\w.]{1,30}\/?$/.test(link.pathname)) continue;
            if (['direct','explore','reels','stories','accounts','create'].includes(name)) continue;
            if (link.textContent.trim().toLowerCase().split(/\s+/).includes(name)) names.add(name);
        }
    }

    // Only keep names seen on this list. Instagram recycles rows as the user scrolls.
    window.focusGramNames = countOnly => {
        if (!enabled) names.clear();
        collect();
        return countOnly ? names.size : Array.from(names);
    };
    if (enabled) {
        let queued = false;
        const schedule = () => {
            if (queued || !/\/(following|followers)\/?$/.test(location.pathname)) return;
            queued = true;
            requestAnimationFrame(() => { queued = false; collect(); });
        };
        document.addEventListener('scroll', schedule, {capture:true, passive:true});
        setInterval(() => {
            if (route !== location.pathname.toLowerCase()) collect();
        }, 400);
    }
})();
