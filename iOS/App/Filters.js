(() => {
    if (!['instagram.com', 'www.instagram.com'].includes(location.hostname)) return;
    const rules = __RULES__;
    const style = document.createElement('style');
    const blocked = [];
    if (rules.reels) blocked.push('reel', 'reels');
    if (rules.explore) blocked.push('explore');
    const selectors = blocked.flatMap(section =>
        ["/", "https://www.instagram.com/", "https://instagram.com/"].flatMap(prefix =>
            [`a[href^="${prefix}${section}/" i]`, `a[href="${prefix}${section}" i]`]));
    if (rules.feed) selectors.push('a[href="/"]');
    style.textContent = selectors.length ? selectors.join(',') + '{display:none!important}' : '';
    if (rules.feed) style.textContent += 'html[data-fg-home] main :is(article,[role="article"]){display:none!important}';
    if (rules.mono) style.textContent += 'html{filter:grayscale(1)!important}';
    style.textContent += 'html[data-fg-home] [data-fg-filtered]{display:none!important}';
    if (!rules.recommendations) {
        style.textContent += `
            html[data-fg-home] [data-testid="suggested-users"],
            html[data-fg-home] :is(aside, section, [role="complementary"]):has(a[href="/explore/people/"]):not(:has(article, [role="article"])) {
                display: none !important;
            }`;
    }

    const adLabels = new Set([
        'ad', 'sponsored', 'реклама', 'рекламная публикация', 'спонсовано', 'διαφήμιση',
        'χορηγούμενη', 'gesponsert', 'werbung', 'sponsorisé', 'publicidad', 'patrocinado',
        'sponsorizzato', 'sponsorlu', 'promocionado', 'рекламний допис'
    ]);
    const suggestionLabels = new Set([
        'suggested for you', 'suggested posts', 'suggested post', 'suggestions for you',
        'recommended for you', 'рекомендации', 'рекомендации для вас', 'рекомендуем вам',
        'рекомендуемое', 'рекомендуемые публикации', 'рекомендуемая публикация',
        'рекомендовано для вас', 'προτάσεις για εσάς'
    ]);
    const post = 'article, [role="article"]';
    const normalize = value => (value || '').normalize('NFKC').toLowerCase()
        .replace(/[\u200b-\u200f\u2060\ufeff]/g, '').replace(/\s+/g, ' ').trim();

    function filtered(card) {
        if (rules.hideAds && adLabels.has(normalize(card.getAttribute('aria-label')))) return true;
        if (rules.hideAds && card.querySelector('a[href^="/ads/"], a[href^="/ad_"], a[href^="https://ads.instagram.com/"]')) return true;
        // Some web layouts omit <header>. Bound the fallback to the author row
        // before the post media or menu, never to the caption or comments.
        const header = card.querySelector('header');
        const boundary = !header && card.querySelector('video, picture, img:not(a img), [aria-label="More options"], [aria-label="Ещё"]');
        const labels = (header || card).querySelectorAll('span, [dir="auto"], [aria-label], h2, h3, [role="heading"]');
        for (const node of labels) {
            if (boundary && (node === boundary || (node.compareDocumentPosition(boundary) & Node.DOCUMENT_POSITION_PRECEDING))) break;
            if (!header && !boundary && !node.matches('[aria-label],h2,h3,[role="heading"]')) continue;
            if (node.closest('form, [contenteditable="true"], [role="dialog"]')) continue;
            if (node.closest('a[href]') && normalize(node.textContent) === 'ad') continue;
            const aria = normalize(node.getAttribute('aria-label'));
            const text = node.childElementCount < 15 && !node.querySelector('img, video, svg')
                ? normalize(node.textContent) : '';
            if (rules.hideAds && (adLabels.has(aria) || adLabels.has(text.replace(/\s/g,'')) || adLabels.has(text))) return true;
            if (!rules.recommendations && (suggestionLabels.has(aria) || suggestionLabels.has(text))) return true;
        }
        return false;
    }

    function inspect(card) {
        if (!card.isConnected || card.closest('[role="dialog"]')) return;
        const hide = filtered(card);
        card.toggleAttribute('data-fg-filtered', hide);
        if (hide) card.querySelectorAll('video').forEach(video => video.pause());
    }

    // Re-evaluate only changed posts, including recycled cards in an infinite feed.
    const changes = new MutationObserver(records => {
        if (location.pathname !== '/') return;
        const dirty = new Set();
        for (const record of records) {
            const target = record.target.nodeType === Node.ELEMENT_NODE ? record.target : record.target.parentElement;
            const parent = target?.closest(post);
            if (parent) dirty.add(parent);
            for (const node of record.addedNodes) {
                if (node.nodeType !== Node.ELEMENT_NODE) continue;
                if (node.matches(post)) dirty.add(node);
                node.querySelectorAll(post).forEach(card => dirty.add(card));
            }
        }
        dirty.forEach(inspect);
    });

    document.addEventListener('play', event => {
        if (location.pathname === '/' && event.target instanceof HTMLVideoElement &&
            event.target.closest('[data-fg-filtered]')) event.target.pause();
    }, true);

    // Keep explicit Home taps in Following mode, without redirecting login or Back.
    const auth = /^\/(accounts|challenge|login|signup|two_factor|onetap|auth|oauth|privacy)(\/|$)/i;
    if (!rules.recommendations && !rules.feed) {
        document.addEventListener('click', event => {
            if (auth.test(location.pathname) || event.defaultPrevented || event.button !== 0 ||
                event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
            const link = event.target.closest?.('a[href="/"]');
            if (!link || link.closest('form, article, [role="dialog"]')) return;
            event.preventDefault();
            event.stopPropagation();
            location.assign('/?variant=following');
        }, true);
    }

    let watching = false;
    function update() {
        const path = location.pathname.toLowerCase();
        const home = path === '/';
        const watch = home && !rules.feed && (rules.hideAds || !rules.recommendations);
        document.documentElement?.toggleAttribute('data-fg-home', home);
        if (watch !== watching) {
            watching = watch;
            changes.disconnect();
            if (watch) {
                changes.observe(document, {subtree: true, childList: true, characterData: true,
                    attributes: true, attributeFilter: ['aria-label', 'href', 'role']});
                document.querySelectorAll(post).forEach(inspect);
            } else {
                document.querySelectorAll('[data-fg-filtered]').forEach(card => card.removeAttribute('data-fg-filtered'));
            }
        }
        if (auth.test(path)) {
            style.remove();
            return;
        }
        if (blocked.includes(path.split('/')[1])) {
            location.replace('/direct/inbox/');
            return;
        }
        if (!style.isConnected && document.documentElement) document.documentElement.append(style);
    }
    update();
    setInterval(update, 250);
})();
