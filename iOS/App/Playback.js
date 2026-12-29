(() => {
    if (!['instagram.com', 'www.instagram.com'].includes(location.hostname)) return;
    const inFeed = () => location.pathname === '/' || /^\/(p|explore)(\/|$)/.test(location.pathname);
    const originalPlay = HTMLVideoElement.prototype.play;
    let selected = null;

    // A feed may preload other players in the very same trusted gesture.
    // Grant only the player underneath the tap, including overlaid play buttons.
    function playerAt(event) {
        const target = event.target;
        if (!(target instanceof Element) || target.closest('form, [contenteditable="true"]')) return;
        if (target instanceof HTMLVideoElement) return target;
        const card = target.closest('article, [role="article"]');
        const keyboard = event.type === 'click' && event.detail === 0;
        for (let parent = target; parent && parent !== document.body; parent = parent.parentElement) {
            const videos = parent.querySelectorAll('video');
            if (videos.length) {
                for (const video of videos) {
                    const r = video.getBoundingClientRect();
                    if (!r.width || !r.height) continue;
                    if (keyboard && videos.length === 1 && target.closest('button, [role="button"]')) return video;
                    if (event.clientX >= r.left && event.clientX <= r.right &&
                        event.clientY >= r.top && event.clientY <= r.bottom) return video;
                }
                return;
            }
            if (parent === card) return;
        }
    }

    const source = video => video.srcObject || video.getAttribute('src') || video.currentSrc;
    const visibility = new IntersectionObserver(entries => {
        for (const entry of entries) {
            if (entry.target === selected?.video && !entry.isIntersecting && !entry.target.webkitDisplayingFullscreen) {
                reset();
            }
        }
    });

    function reset() {
        const video = selected?.video;
        selected = null;
        visibility.disconnect();
        if (video && !video.paused) video.pause();
    }

    function choose(event) {
        if (!event.isTrusted || !inFeed() || event.button !== 0) return;
        const video = playerAt(event);
        if (!video || video.closest('[data-fg-filtered]')) return;
        if (selected?.video !== video) reset();
        selected = {video, source: source(video), expires: performance.now() + 1800};
        visibility.observe(video);
    }

    function allowed(video) {
        if (!inFeed()) return true;
        if (selected?.video !== video || video.closest('[data-fg-filtered]')) return false;
        const src = source(video);
        if (performance.now() > selected.expires || (selected.source && selected.source !== src)) return false;
        if (!selected.source && src) selected.source = src;
        return true;
    }

    // Only completed taps qualify. Touching a video to scroll must not unlock it.
    window.addEventListener('pointerup', choose, true);
    window.addEventListener('click', choose, true);
    window.addEventListener('pagehide', reset);

    HTMLVideoElement.prototype.play = function (...args) {
        if (!allowed(this)) return Promise.reject(new DOMException('Tap this video to play', 'NotAllowedError'));
        return originalPlay.apply(this, args);
    };

    // Native autoplay, media controls and cached play functions bypass the JS method.
    function check(event) {
        const video = event.target;
        if (!(video instanceof HTMLVideoElement) || !inFeed()) return;
        if (!allowed(video)) {
            video.pause();
        } else {
            selected.expires = Infinity;
        }
    }
    for (const type of ['play', 'playing']) window.addEventListener(type, check, true);
    for (const type of ['ended', 'pause', 'emptied']) {
        window.addEventListener(type, event => {
            if (event.target === selected?.video && event.target.paused) reset();
        }, true);
    }
})();
