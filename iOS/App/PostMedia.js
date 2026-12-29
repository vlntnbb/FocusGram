(() => {
    if (!['instagram.com', 'www.instagram.com'].includes(location.hostname)) return;

    function allowPostVideo(input) {
        if (!(input instanceof HTMLInputElement) || input.type !== 'file') return;
        const path = location.pathname;
        if (__DOCUMENTS__ && /^\/direct\/t\//i.test(path) && !input.hasAttribute('capture') &&
            /^(image|video|audio)\//i.test(input.accept) && !/avatar|profile/i.test(input.name)) {
            input.accept = '*/*';
            return;
        }
        if (path !== '/' && !/^\/create(?:\/|$)/i.test(path)) return;
        const label = [input.name, input.id, input.getAttribute('aria-label')].join(' ');
        if (/avatar|profile|аватар|профил/i.test(label)) return;

        const types = input.accept.toLowerCase().split(',').map(type => type.trim()).filter(Boolean);
        if (!types.length || !types.every(type => /^(image\/|\.(jpe?g|png|heic|heif|webp|gif)$)/.test(type))) return;
        input.accept += ',video/*';
    }

    document.addEventListener('click', event => allowPostVideo(event.target), true);

    // The composer can open a detached input synchronously, before any DOM observer runs.
    for (const method of ['click', 'showPicker']) {
        const original = HTMLInputElement.prototype[method];
        if (typeof original !== 'function') continue;
        HTMLInputElement.prototype[method] = function (...args) {
            allowPostVideo(this);
            return original.apply(this, args);
        };
    }
})();
