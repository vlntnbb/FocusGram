(() => {
    if (!['instagram.com', 'www.instagram.com'].includes(location.hostname)) return;
    const flags = __SITE_OPTIONS__;
    const auth = () => /^\/(accounts|challenge|login|signup|two_factor|onetap|auth|oauth|privacy)(\/|$)/i.test(location.pathname);
    const listRoute = () => location.pathname.toLowerCase().match(/^\/([\w.]{1,30})\/(followers|following)\/?$/);
    let list;
    const videos = new Map();

    function recordPage(route, target, cursor, users, next, finished, total) {
        if (!route || route[0] !== listRoute()?.[0] || !target || !Array.isArray(users)) return;
        if (!cursor) {
            list = {path: route[0], target: String(target), next: '', users: new Map(), valid: true};
        }
        if (!list || list.path !== route[0] || list.target !== String(target) || list.next !== String(cursor || '')) return;
        list.next = String(next || '');
        for (const user of users) {
            const id = user?.pk_id ?? user?.id ?? user?.pk;
            const name = user?.username;
            if ((typeof id === 'number' && !Number.isSafeInteger(id)) || !/^\d+$/.test(id) || !/^[a-z0-9._]{1,30}$/i.test(name || '')) {
                list.valid = false;
                continue;
            }
            list.users.set(String(id), name.toLowerCase());
        }
        if (Number.isSafeInteger(total)) list.total = total;
        list.complete = list.valid && finished && !list.next && (list.total == null || list.users.size === list.total);
    }

    if (flags.trackLists) {
        window.__fgListProgress = () => {
            if (!list || listRoute()?.[0] !== list.path) return null;
            return [list.users.size, list.total ?? -1, list.complete ? 1 : 0];
        };
        window.__fgListSnapshot = () => {
            if (!list || listRoute()?.[0] !== list.path) return null;
            return JSON.stringify({target: list.target, users: Object.fromEntries(list.users),
                                   complete: !!list.complete, total: list.total});
        };
        setInterval(() => { if (list && listRoute()?.[0] !== list.path) list = null; }, 400);
    }
    if (flags.saveMedia) window.__fgVideo = code => videos.get(code) || '';

    function examine(data, info) {
        if (!data || auth()) return;
        const {url, cursor} = info;
        const route = info.route || (cursor !== null && listRoute());
        if (flags.trackLists && route) {
            const path = url.pathname.match(/^\/api\/v1\/friendships\/(\d+)\/(followers|following)\/?$/);
            if (path && path[2] === route[2] && !url.searchParams.get('query')) {
                recordPage(route, path[1], url.searchParams.get('max_id'), data.users,
                    data.next_max_id, data.has_more === false ||
                    (data.status === 'ok' && !data.next_max_id && data.has_more !== true && data.big_list !== true), data.total_count);
            }
            const user = data.data?.user ?? data.data?.xdt_api__v1__users__web_profile_info?.user;
            const edge = route[2] === 'following' ? user?.edge_follow : user?.edge_followed_by;
            if (edge?.edges && (!user.username || user.username.toLowerCase() === route[1])) {
                const end = edge.page_info?.has_next_page === false;
                recordPage(route, user.id, cursor, edge.edges.map(item => item.node),
                    end ? '' : edge.page_info?.end_cursor, end, edge.count);
            }
        }
        if (!flags.saveMedia || location.pathname.startsWith('/direct/')) return;
        let budget = 6000;
        function scan(node, depth) {
            if (!node || typeof node !== 'object' || depth > 16 || --budget < 0) return;
            const code = node.code || node.shortcode;
            if (typeof code === 'string' && /^[\w-]{3,64}$/.test(code)) {
                const variants = Array.isArray(node.video_versions) ? node.video_versions : [];
                const src = node.video_url || variants.slice().sort((a,b) => b.width - a.width)[0]?.url;
                if (typeof src === 'string' && src.startsWith('https://')) {
                    videos.set(code, src);
                    if (videos.size > 64) videos.delete(videos.keys().next().value);
                }
            }
            for (const key of Object.keys(node)) if (typeof node[key] === 'object') scan(node[key], depth + 1);
        }
        scan(data, 0);
    }

    function request(raw, body, header) {
        if (auth() || typeof raw !== 'string') return;
        let url;
        try { url = new URL(raw, location.origin); } catch { return; }
        if (url.origin !== location.origin) return;
        const graphql = /^\/(api\/)?graphql(\/|$)/.test(url.pathname);
        if (!graphql && !/^\/api\/v1\/(friendships|clips|media|feed)\//.test(url.pathname)) return;
        let cursor = '', name = header || '', documentID;
        if (graphql) {
            let json;
            if (typeof body === 'string' && body.trimStart().startsWith('{')) {
                try { json = JSON.parse(body); } catch { return; }
            }
            const params = typeof body === 'string' && !json ? new URLSearchParams(body) :
                body instanceof URLSearchParams || body instanceof FormData ? body : url.searchParams;
            documentID = String(json?.doc_id || params.get('doc_id') || '');
            name = name || json?.operationName || params.get('fb_api_req_friendly_name') || params.get('operationName') || '';
            if (flags.trackLists && (listRoute() || /^\/[\w.]{1,30}\/?$/.test(location.pathname))) {
                try { cursor = (json?.variables || JSON.parse(params.get('variables') || '{}')).after || ''; } catch { cursor = null; }
            }
        }
        const blocked = graphql && (
            (flags.hideRead && /^(PolarisDirectMarkAsSeen|UsePolarisMarkThreadSeen|UseIGDMarkThreadAsRead|DirectThreadMarkItemsSeen|DirectSeen|DirectMarkAsSeen|IGDMarkThreadAsRead)Mutation$/i.test(name)) ||
            (flags.hideTyping && /^(PolarisDirectSendTyping|DirectSendTyping|IGDSendTyping|SendTypingIndicator|PolarisDirectSendTypingIndicator|DirectSendTypingIndicator)Mutation$/i.test(name)) ||
            (flags.hideSeen && (['26997980659837802', '9647304595318258'].includes(documentID) ||
                /^(PolarisStoriesV3MarkStorySeen|PolarisStoriesMarkAsSeen|PolarisStorySeen|MarkStorySeen|IGStorySeen|StoriesUpdateSeen|PolarisStoriesSeen|UsePolarisStoriesV3Seen|SeenStoriesUpdate|PolarisAPIReelSeen|PolarisAPIForceStorySeen)Mutation$/i.test(name))));
        const route = flags.trackLists && cursor !== null ? listRoute() : null;
        const openingList = flags.trackLists && /^\/[\w.]{1,30}\/?$/.test(location.pathname) &&
            (graphql || /^\/api\/v1\/friendships\/\d+\/(followers|following)\/?$/.test(url.pathname));
        if (!blocked && !route && !openingList && (!flags.saveMedia || location.pathname.startsWith('/direct/'))) return;
        return {url, route, cursor, blocked};
    }

    if (flags.trackLists || flags.saveMedia || flags.hideRead || flags.hideTyping || flags.hideSeen) {
        const original = window.fetch;
        window.fetch = function(input, init) {
            const raw = typeof input === 'string' ? input : input?.url || input?.href;
            const headers = init?.headers || input?.headers;
            const info = request(raw, init?.body, headers?.get?.('X-FB-Friendly-Name') || headers?.['X-FB-Friendly-Name'] || headers?.['x-fb-friendly-name']);
            if (info?.blocked) return Promise.reject(new DOMException('Activity disabled', 'AbortError'));
            const pending = original.apply(this, arguments);
            if (info) pending.then(response => {
                if (response.ok && /json/i.test(response.headers.get('Content-Type') || '')) {
                    return response.clone().json().then(json => examine(json, info));
                }
            }).catch(() => {});
            return pending;
        };
        const proto = XMLHttpRequest.prototype, open = proto.open, send = proto.send, header = proto.setRequestHeader;
        const requests = new WeakMap();
        proto.open = function(method, url) {
            requests.set(this, {url: String(url)});
            return open.apply(this, arguments);
        };
        proto.setRequestHeader = function(key, value) {
            if (requests.has(this) && key.toLowerCase() === 'x-fb-friendly-name') requests.get(this).name = value;
            return header.apply(this, arguments);
        };
        proto.send = function(body) {
            const req = requests.get(this);
            const info = request(req?.url, body, req?.name);
            if (info?.blocked) {
                this.abort();
                queueMicrotask(() => {
                    this.dispatchEvent(new ProgressEvent('abort'));
                    this.dispatchEvent(new ProgressEvent('loadend'));
                });
                return;
            }
            if (info) this.addEventListener('loadend', () => {
                if (this.status !== 200 || !/json/i.test(this.getResponseHeader('Content-Type') || '')) return;
                try { examine(this.responseType === 'json' ? this.response : JSON.parse(this.responseText), info); } catch {}
            }, {once:true});
            return send.apply(this, arguments);
        };
    }

    if (flags.bioFonts) {
        setInterval(() => {
            if (!/^\/accounts\/edit\/?$/.test(location.pathname)) return;
            const field = document.querySelector('textarea[name="biography"],textarea#pepBio,textarea[aria-label="Bio"],textarea[aria-label="О себе"]');
            if (!field || field.previousElementSibling?.hasAttribute('data-fg-fonts')) return;
            const row = document.createElement('div');
            row.setAttribute('data-fg-fonts', '');
            for (const [label, offset] of [['Aa',65],['𝐀𝐚',0x1D400],['𝑨𝒂',0x1D468],['𝙰𝚊',0x1D670]]) {
                const button = document.createElement('button');
                button.type = 'button';
                button.style.cssText = 'background:#80808022;color:inherit;padding:8px 12px;border:0;border-radius:8px;margin:2px';
                button.textContent = label;
                button.onclick = () => {
                    let start = field.selectionStart, end = field.selectionEnd;
                    if (start === end) { start = 0; end = field.value.length; }
                    const text = Array.from(field.value.slice(start,end), c => {
                        const plain = c.normalize('NFKC');
                        if (!/^[a-z]$/i.test(plain)) return c;
                        const i = plain.charCodeAt(0);
                        return String.fromCodePoint(i < 97 ? offset+i-65 : (offset === 65 ? 97 : offset+26)+i-97);
                    }).join('');
                    field.setRangeText(text, start, end, 'select');
                    field.dispatchEvent(new Event('input',{bubbles:true}));
                };
                row.append(button);
            }
            field.before(row);
        }, 600);
    }
})();
