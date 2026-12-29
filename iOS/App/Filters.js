(() => {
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
    if (rules.feed) style.textContent += 'html[data-fg-home] main article{display:none!important}';
    if (rules.mono) style.textContent += 'html{filter:grayscale(1)!important}';

    // Instagram changes routes without a full document navigation.
    function update() {
        const path = location.pathname.toLowerCase();
        if (!['instagram.com', 'www.instagram.com'].includes(location.hostname) ||
            /^\/(accounts|challenge|login|signup|two_factor|onetap|auth|oauth|privacy)(\/|$)/.test(path)) {
            style.remove();
            return;
        }
        if (blocked.includes(path.split('/')[1])) {
            location.replace('/direct/inbox/');
            return;
        }
        if (rules.feed) document.documentElement?.toggleAttribute('data-fg-home', path === '/');
        if (!style.isConnected && document.documentElement) document.documentElement.append(style);
    }
    update();
    setInterval(update, 250);
})();
