(() => {
    if (!['instagram.com', 'www.instagram.com'].includes(location.hostname)) return;
    const viewer = /^\/stories\/(?!highlights(?:\/|$)|archive(?:\/|$))[\w.]{1,30}(?:\/\d+)?\/?$/i;
    const thread = /^\/direct\/t\/[\w-]+\/?$/;
    const mention = /mentioned you in (?:their|a|his|her) stor(?:y|ies)|(?:(?:упомянул|отметил)(?:а|и|\(-а\)|\(а\))?|упоминает|отмечает) (?:вас|тебя) в (?:своей )?(?:истории|сторис)/i;
    const unavailable = /story (?:is )?(?:no longer available|unavailable|expired)|история (?:больше )?недоступна|срок действия истории ист[её]к/i;
    const editorLabel = /^(?:add (?:this )?(?:to (?:your|my) story|story to your story)|добавить (?:это )?в (?:свою |вашу |мою )?историю|добавить историю к себе)$/i;
    const normalize = s => (s || '').replace(/\s+/g,' ').trim();
    const card = '[data-testid="story-mention"],[data-attachment-type="story_mention"],[data-mention-type="story"]';
    const group = '[role="row"],[role="listitem"],[data-message-id],li,article';
    let clearTimer;
    function clear() {
        document.querySelectorAll('[data-fg-repost]').forEach(node => node.removeAttribute('data-fg-repost'));
    }
    function visible(node) {
        if (node.closest('[hidden],[aria-hidden="true"],[inert],[data-fg-private],nav,aside,form,[contenteditable="true"]')) return false;
        const r = node.getBoundingClientRect();
        if (!r.width || !r.height || r.right <= 0 || r.bottom <= 0 || r.left >= innerWidth || r.top >= innerHeight) return false;
        const style = getComputedStyle(node);
        return style.visibility === 'visible' && style.opacity !== '0';
    }
    function validLink(node) {
        return !node || (node.origin === location.origin && viewer.test(node.pathname));
    }
    function hasMention() {
        const markers = document.querySelectorAll(card + ',a[href*="/stories/"],[aria-label*="mentioned you in" i],[aria-label*="вас в своей истории"],img[alt*="mentioned you in" i],img[alt*="вас в своей истории"]');
        for (const marker of markers) {
            if (!validLink(marker.closest('a')) || !visible(marker)) continue;
            const row = marker.closest(group) || marker.parentElement || marker;
            // Confine matching to the story card. Do not copy the chat into the app.
            const area = row.matches('main,body,[role="log"]') ? marker : row;
            const label = normalize([marker.getAttribute('aria-label'),marker.getAttribute('alt'),area.textContent.slice(0, 420)].join(' '));
            if (unavailable.test(label)) continue;
            if (marker.matches(card) || mention.test(label)) return true;
        }
        return false;
    }
    window.focusGramRepost = highlight => {
        const path = location.pathname;
        const inChat = thread.test(path) || !!window.focusGramThread?.();
        if (!inChat && !viewer.test(path)) return 'none';
        const prompted = inChat && hasMention();
        if (inChat && !highlight && !prompted) return 'none';
        const actions = document.querySelectorAll('button,[role="button"],a[href^="/create/"]');
        const eligible = [];
        for (const node of actions) {
            if (node.matches(':disabled,[aria-disabled="true"]') ||
                !editorLabel.test(normalize(node.getAttribute('aria-label') || node.textContent)) || !visible(node)) continue;
            const link = node.closest('a');
            if (link && (link.origin !== location.origin || !/^\/create\/(?:story|stories|reshare)(?:\/|$)/.test(link.pathname))) continue;
            eligible.push(node);
        }
        if (!eligible.length) return prompted ? 'mention' : 'none';
        if (highlight) {
            clear();
            if (!document.getElementById('fg-repost-style')) {
                const style = document.createElement('style');
                style.id = 'fg-repost-style';
                style.textContent = '[data-fg-repost]{outline:3px solid #8cf7bd!important;outline-offset:2px!important;border-radius:8px}';
                document.documentElement.append(style);
            }
            eligible.forEach(node => node.setAttribute('data-fg-repost',''));
            clearTimeout(clearTimer);
            clearTimer = setTimeout(clear, 6000);
        }
        return 'editor';
    };
})();
