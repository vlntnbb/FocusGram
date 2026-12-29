(() => {
    if (!['instagram.com', 'www.instagram.com'].includes(location.hostname)) return;
    const pending = new WeakSet();
    let activeInput;

    function prepare(input) {
        if (!(input instanceof HTMLInputElement) || input.type !== 'file' ||
            input.disabled || input.hasAttribute('capture') || input.webkitdirectory) return;
        const path = location.pathname;
        const label = [input.name, input.id, input.getAttribute('aria-label')].join(' ');
        if (/avatar|profile|аватар|профил/i.test(label)) return;
        if (__DOCUMENTS__ && /^\/direct\/t\//i.test(path) && /^(image|video|audio)\//i.test(input.accept)) {
            input.accept = '*/*';
            return;
        }
        if (path !== '/' && !/^\/create(?:\/|$)/i.test(path)) return;
        if (/story|stories|истори/i.test(label) || /^\/create\/(?:story|reel|avatar)(\/|$)/i.test(path)) return;
        const types = input.accept.toLowerCase().split(',').map(type => type.trim()).filter(Boolean);
        if (!types.length || !types.every(type => /^(image\/|video\/|\.(jpe?g|png|heic|heif|webp|gif|mp4|mov|m4v)$)/.test(type))) return;
        if (!types.some(t => /^(video\/|\.(mp4|mov|m4v)$)/.test(t))) input.accept += ',video/*';
        if (!types.some(t => /^(image\/|\.(jpe?g|png|heic|heif|webp|gif)$)/.test(t))) input.accept += ',image/*';
        input.multiple = true;
        if (pending.has(input) || !navigator.userActivation?.isActive) return;
        pending.add(input);
        // Keep a detached composer alive until WebKit returns the selected files.
        activeInput = input;
        const release = () => {
            if (activeInput === input) activeInput = null;
            input.removeEventListener('change', release);
            input.removeEventListener('cancel', release);
        };
        input.addEventListener('change', release);
        input.addEventListener('cancel', release);
        window.webkit?.messageHandlers?.postPicker?.postMessage('post');
        setTimeout(() => pending.delete(input), 0);
    }

    document.addEventListener('click', event => prepare(event.target), true);
    // Instagram can synchronously click a detached file input before a mutation observer runs.
    for (const method of ['click', 'showPicker']) {
        const original = HTMLInputElement.prototype[method];
        if (typeof original !== 'function') continue;
        HTMLInputElement.prototype[method] = function (...args) {
            prepare(this);
            return original.apply(this, args);
        };
    }
})();
