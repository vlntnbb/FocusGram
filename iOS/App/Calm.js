(() => {
    if (!['instagram.com', 'www.instagram.com'].includes(location.hostname)) return;
    const {options, reels, explore, feed} = __RULES__;
    const targets = [];
    if (!feed && options.blurFeed) targets.push('html[data-focus-area="feed"] :is(article,[role="article"]) :is(img,video):not(header *,a[href^="/stories/"] *)');
    if (!explore && options.blurExplore) targets.push('html[data-focus-area="grid"] :is(main,[role="main"]) :is(a[href^="/p/"],a[href^="/reel/"]) :is(img,video)');
    if (!reels && options.blurReels) targets.push('html[data-focus-area="reel"] video');
    const search = options.storySearch && !options.minimal && !options.stories;
    const limitSwipe = !reels && options.singleReel;
    if (!targets.length && !search && !limitSwipe) return;

    const style = document.createElement('style');
    const media = targets.join(',');
    if (media) style.textContent = ':is(' + media + '):not([data-fg-open]) {filter:blur(20px)!important;clip-path:inset(0);-webkit-touch-callout:none}';
    style.textContent += '[data-fg-viewer-miss],[data-fg-miss]{display:none!important}';
    let area = '', previous = new URL(document.referrer || location.href).pathname;
    let single = false, traySearch, held;
    const stories = 'a[href^="/stories/"]:not([href^="/stories/highlights/"])';

    let viewerField;
    function searchField(label, filter) {
        const input = document.createElement('input');
        input.type = 'search';
        input.placeholder = label;
        input.setAttribute('aria-label', label);
        input.style.cssText = 'display:block;width:94%;margin:8px auto;padding:9px 14px;border:none;border-radius:12px;background:#8882;color:inherit;font-size:16px';
        input.addEventListener('input', filter);
        return input;
    }

    function filterViewers() {
        const query = viewerField.value.trim().toLowerCase().replace(/^@/, '');
        const dialog = viewerField.closest('[role="dialog"]');
        if (!dialog) return;
        for (const link of dialog.querySelectorAll('a[href^="/"]')) {
            if (!/^\/[a-z0-9._]{1,30}\/?$/i.test(link.pathname)) continue;
            const row = link.closest('[role="listitem"],li,.x1qnrgzn') || link;
            const matches = (link.pathname + ' ' + row.textContent).toLowerCase().includes(query);
            row.toggleAttribute('data-fg-viewer-miss', !matches);
        }
    }

    function updateViewers() {
        const heading = area === 'stories' && Array.from(document.querySelectorAll(
            '[role="dialog"] :is(h1,h2,[role="heading"],div,span)'
        )).find(node => !node.children.length && /^(viewers|зрители|просмотры|посмотрели)(\s*[·:]?\s*\d+)?$/i.test(node.textContent.trim()));
        if (viewerField && (!heading || viewerField.closest('[role="dialog"]') !== heading.closest('[role="dialog"]'))) {
            viewerField.remove();
            viewerField = null;
            document.querySelectorAll('[data-fg-viewer-miss]').forEach(row => row.removeAttribute('data-fg-viewer-miss'));
        }
        if (!heading) return;
        if (!viewerField?.isConnected) {
            viewerField = searchField('Поиск среди зрителей', filterViewers);
            const title = heading.closest('h1,h2,[role="heading"]') || heading;
            title.after(viewerField);
        }
        if (viewerField.value) filterViewers();
    }

    function filterStories() {
        const query = traySearch.value.trim().toLowerCase().replace(/^@/, '');
        traySearch.nextElementSibling?.querySelectorAll(stories).forEach(item => {
            const name = item.pathname.split('/')[2] || '';
            const row = item.closest('li,[role="listitem"]') || item;
            row.toggleAttribute('data-fg-miss', !!query && !name.toLowerCase().includes(query));
        });
    }

    function updateStories() {
        if (traySearch && (area !== 'feed' || !traySearch.isConnected || !traySearch.nextElementSibling?.querySelector(stories))) {
            traySearch?.remove();
            document.querySelectorAll('[data-fg-miss]').forEach(item => item.removeAttribute('data-fg-miss'));
            traySearch = null;
        }
        if (area !== 'feed' || feed) return;
        if (!traySearch) {
            const tray = document.querySelector('[data-pagelet*="story_tray"], [data-testid="story-tray"], [role="list"]:has(' + stories + ')');
            if (!tray?.querySelector(stories) || tray.closest('article,[role="dialog"]')) return;
            traySearch = searchField('Поиск по историям', filterStories);
            tray.before(traySearch);
        }
        if (traySearch.value) filterStories();
    }

    function release() {
        held?.removeAttribute('data-fg-open');
        held = null;
    }

    function update() {
        const path = location.pathname;
        const next = path === '/' ? 'feed' : path.startsWith('/stories/') ? 'stories' : /^\/explore(\/|$)/.test(path) ? 'grid' :
            /^\/reels?(\/|$)/.test(path) ? 'reel' : '';
        if (next !== area || path !== previous) {
            single = limitSwipe && next === 'reel' && (single || previous.startsWith('/direct/'));
            area = next;
            previous = path;
            release();
            document.querySelectorAll('[data-fg-open]').forEach(node => node.removeAttribute('data-fg-open'));
        }
        const root = document.documentElement;
        if (!root) return;
        if (search && (area === 'stories' || viewerField)) updateViewers();
        if (!area && !single && !style.isConnected) return;
        if (area && root.dataset.focusArea !== area) root.dataset.focusArea = area;
        if (!area) { root.removeAttribute('data-focus-area'); style.remove(); if (search && traySearch) updateStories(); return; }
        if (!style.isConnected) root.append(style);
        if (search) updateStories();
    }

    if (media) {
        function find(event) {
            if (!area || !(event.target instanceof Element) || event.target.closest('form,header,[role="dialog"]')) return;
            const candidate = document.elementsFromPoint(event.clientX, event.clientY).find(node => node.matches(media));
            return candidate;
        }
        if (options.hold) {
            window.addEventListener('pointerdown', event => {
                release();
                held = find(event);
                held?.setAttribute('data-fg-open', '');
            }, true);
            for (const name of ['pointerup', 'pointercancel', 'blur', 'pagehide']) window.addEventListener(name, release, true);
            document.addEventListener('visibilitychange', release);
        }
        window.addEventListener('click', event => {
            const node = find(event);
            if (!node || node.hasAttribute('data-fg-open')) return;
            event.preventDefault();
            event.stopImmediatePropagation();
            if (!options.hold) node.setAttribute('data-fg-open', '');
        }, true);
        new MutationObserver(records => {
            for (const record of records) record.target.removeAttribute('data-fg-open');
        }).observe(document, {subtree: true, attributes: true, attributeFilter: ['src', 'srcset', 'poster']});
    }

    if (limitSwipe) {
        const stop = event => {
            if (event.touches?.length > 1 || event.ctrlKey || window.visualViewport?.scale > 1.01) return;
            if (single && event.target instanceof Element && !event.target.closest('input,textarea,[role="dialog"],[contenteditable]')) event.preventDefault();
        };
        window.addEventListener('touchmove', stop, {capture: true, passive: false});
        window.addEventListener('wheel', stop, {capture: true, passive: false});
    }
    update();
    setInterval(update, 350);
})();
