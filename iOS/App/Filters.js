(() => {
    if (!['instagram.com', 'www.instagram.com'].includes(location.hostname)) return;
    const rules = __RULES__;
    const options = rules.options;
    const style = document.createElement('style');
    const blocked = [];
    if (rules.reels) blocked.push('reel', 'reels');
    if (rules.explore) blocked.push('explore');
    if (options.stories || options.minimal) blocked.push('stories');
    if (options.direct && !options.minimal) blocked.push('direct');
    if (options.shop || options.minimal) blocked.push('shop', 'shopping');
    const selectors = blocked.flatMap(section =>
        ["/", "https://www.instagram.com/", "https://instagram.com/"].flatMap(prefix =>
            [`a[href^="${prefix}${section}/" i]`, `a[href="${prefix}${section}" i]`]));
    if (rules.feed) selectors.push('a[href="/"]');
    style.textContent = selectors.length ? selectors.join(',') + '{display:none!important}' : '';
    if (rules.feed) style.textContent += 'html[data-fg-home] main :is(article,[role="article"]){display:none!important}';
    style.textContent += 'html[data-fg-mono]{filter:grayscale(1)!important}';
    if (options.stories || options.minimal) style.textContent += `
        [data-pagelet*="story_tray"], [data-testid="story-tray"],
        html[data-fg-home] :is([aria-label="Stories" i], [aria-label="Истории" i]),
        html[data-fg-home] :is([role="list"],[role="listbox"]):has(a[href^="/stories/"])
        {display:none!important}`;
    if (options.notes || options.minimal) style.textContent += `
        html[data-fg-inbox-page] :is([data-testid="notes-tray"], [data-pagelet*="notes_tray"],
            [aria-label="Notes"], [aria-label="Заметки"], ul:has(li .xsnw5ke))
        {display:none!important}`;
    if (options.likes || options.minimal) style.textContent += `
        :is(article,[role="article"]) :is(a[href*="/liked_by/"], [data-testid="like-count"],
        span:has(> a[href*="/liked_by/"])) {display:none!important}`;
    if (options.followers) style.textContent += `
        header :is(a[href$="/followers/"],a[href$="/following/"]) :is(span[title],span:first-child),
        header :is([data-testid="followers-count"],[data-testid="following-count"]) {visibility:hidden!important}`;
    if (options.minimal) style.textContent += '[data-testid="suggested-users"]{display:none!important}';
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
        if (rules.hideAds && (card.matches('[data-sponsored="true"],[data-ad-id]') ||
            card.querySelector('header [data-testid="sponsored-label"],[data-testid="ad-badge"]'))) return true;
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

    // Instagram can keep an offset on the inbox item after Reels and Explore
    // disappear. Align the actual icon, moving its hit target and badge together.
    const inbox = [
        'a[href="/direct"]', 'a[href="/direct/"]', 'a[href^="/direct/inbox"]',
        'a[href^="https://www.instagram.com/direct/inbox"]',
        'svg[aria-label="Messenger"]', 'svg[aria-label="Direct"]',
        'svg[aria-label="Messages"]', 'svg[aria-label="Сообщения"]'
    ].join(',');
    const homeLink = 'a[href="/"], a[href^="/?variant="], svg[aria-label="Home"], svg[aria-label="Главная"]';
    let centered = null;
    style.textContent += '[data-fg-inbox]{translate:var(--fg-inbox-x) 0!important}';

    function bottomInbox() {
        for (const item of document.querySelectorAll(inbox)) {
            const button = item.closest('a, button, [role="button"], [role="link"], [role="tab"]');
            if (!button || button.closest('article, form, [role="dialog"]')) continue;
            const icon = button.querySelector('svg') || button;
            const rect = icon.getBoundingClientRect();
            if (!rect.width || rect.bottom < innerHeight - 80 || rect.top >= innerHeight) continue;
            let target = button;
            for (let row = button.parentElement; row && row !== document.body; row = row.parentElement) {
                const bounds = row.getBoundingClientRect();
                if (bounds.height > 96) break;
                if (bounds.width >= innerWidth * 0.8 && row.querySelector(homeLink)) {
                    return {target, center: rect.left + rect.width / 2};
                }
                // Inline links cannot be translated. Include small wrappers that
                // clip the link or hold the unread badge alongside it.
                if (bounds.width && (bounds.width <= 72 || getComputedStyle(target).display === 'inline')) {
                    target = row;
                }
            }
        }
    }

    function alignInbox() {
        const match = bottomInbox();
        if (centered && centered !== match?.target) {
            centered.removeAttribute('data-fg-inbox');
            centered.style.removeProperty('--fg-inbox-x');
            centered = null;
        }
        if (!match) return;
        const delta = innerWidth / 2 - match.center;
        if (Math.abs(delta) < 0.5) return;
        const shift = parseFloat(match.target.style.getPropertyValue('--fg-inbox-x')) || 0;
        const offset = shift + delta;
        if (Math.abs(offset) > innerWidth / 3) return;
        centered = match.target;
        centered.style.setProperty('--fg-inbox-x', offset + 'px');
        centered.setAttribute('data-fg-inbox', '');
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
            location.replace(blocked.includes('direct') ? (rules.recommendations ? '/' : '/?variant=following') : '/direct/inbox/');
            return;
        }
        const now = new Date();
        const minute = now.getHours() * 60 + now.getMinutes();
        const scheduled = options.scheduled && [options, ...options.periods].some(({from, until, enabled}) =>
            enabled !== false && (from < until ? minute >= from && minute < until : from > until && (minute >= from || minute < until)));
        document.documentElement?.toggleAttribute('data-fg-mono', rules.mono || scheduled);
        document.documentElement?.toggleAttribute('data-fg-inbox-page', /^\/direct(\/inbox)?\/?$/.test(path));
        if (!style.isConnected && document.documentElement) document.documentElement.append(style);
        if (!rules.feed && rules.reels && rules.explore && !options.direct) alignInbox();
    }
    update();
    setInterval(update, 250);
})();
