import Foundation

/// WebKit page actions for the selected crop and subsequent Google queries.
/// These run only for a user-committed search, never during selection or hover.
enum GoogleScripts {
    static let upload = #"""
    const bytes = Uint8Array.from(atob(base64), c => c.charCodeAt(0));
    const form = document.createElement('form');
    form.method = 'POST';
    form.enctype = 'multipart/form-data';
    form.action = 'https://lens.google.com/v3/upload';
    const input = document.createElement('input');
    input.type = 'file';
    input.name = 'encoded_image';
    const transfer = new DataTransfer();
    transfer.items.add(new File([bytes], 'selection.jpg', { type: 'image/jpeg' }));
    input.files = transfer.files;
    form.appendChild(input);
    document.body.appendChild(form);
    if (input.files.length !== 1) return 'no-file';
    setTimeout(() => form.submit(), 0);
    return 'submitted';
    """#

    static let refine = #"""
    const find = () => [...document.querySelectorAll('textarea[name="q"], input[name="q"]')]
        .find(el => el.form && el.type !== 'hidden');
    let field = find();
    for (let i = 0; !field && i < 30; i++) {
        await new Promise(r => setTimeout(r, 100));
        field = find();
    }
    if (!field) return 'no-field';
    const proto = field instanceof HTMLTextAreaElement
        ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
    field.focus();
    Object.getOwnPropertyDescriptor(proto, 'value').set.call(field, query);
    field.dispatchEvent(new Event('input', { bubbles: true }));
    setTimeout(() => field.form.requestSubmit(), 0);
    return 'submitted';
    """#

    /// Keep Lens and search result pages legible in Regalia's narrow WebKit pane.
    /// Only the Google header/search form is hidden on result pages; the app's
    /// composer writes edits into that same in-page query form before submitting.
    static let chrome = #"""
    (() => {
      if (!/^((www|lens)\.)?google\.[a-z.]+$/.test(location.hostname)) return;
      if (location.pathname !== '/search') return;
      const RESULTS = '#main, #rcnt, #center_col, #rso, #search, [role="main"]';
      const css = `
        html, body { max-width: 100% !important; overflow-x: clip !important; }
        html:not([data-regalia-reveal]) [data-regalia-hidden] { display: none !important; }
      `;
      const holdsResults = el => el.matches(RESULTS) || el.querySelector(RESULTS) !== null;
      const hide = el => {
        if (!el || el === document.body || el === document.documentElement) return;
        if (holdsResults(el) || el.hasAttribute('data-regalia-hidden')) return;
        el.setAttribute('data-regalia-hidden', '');
      };
      const apply = () => {
        if (!document.getElementById('regalia-style') && document.documentElement) {
          const style = document.createElement('style');
          style.id = 'regalia-style';
          style.textContent = css;
          document.documentElement.appendChild(style);
        }
        document.querySelectorAll('[data-regalia-hidden]').forEach(el => {
          if (holdsResults(el)) el.removeAttribute('data-regalia-hidden');
        });
        if (!document.body || !document.querySelector(RESULTS)) return;
        for (const field of document.querySelectorAll('textarea[name="q"], input[name="q"]')) {
          let node = field.form;
          if (!node || field.type === 'hidden') continue;
          if (field.closest('[data-regalia-hidden]')) continue;
          while (node.parentElement && node.parentElement !== document.body
                 && !holdsResults(node.parentElement)
                 && node.parentElement.offsetHeight <= window.innerHeight * 0.4) {
            node = node.parentElement;
          }
          hide(node);
        }
        document.querySelectorAll('#searchform, #logo').forEach(hide);
      };
      const expandAIOverview = () => {
        const roots = document.querySelectorAll(
          '[data-attrid*="AIOverview"], [data-attrid*="ai_overview"], [data-attrid*="aiOverview"]'
        );
        for (const root of roots) {
          const more = [...root.querySelectorAll('button, [role="button"]')].find(button => {
            const label = (button.getAttribute('aria-label') || button.textContent || '')
              .trim().replace(/\s+/g, ' ').toLowerCase();
            return label === 'show more' || label === 'more';
          });
          if (more && more.getClientRects().length) { more.click(); return true; }
        }
        return false;
      };
      let observer;
      let stopped = false;
      const settle = () => {
        apply();
        expandAIOverview();
        if (!stopped) { stopped = true; observer.disconnect(); }
      };
      observer = new MutationObserver(() => {
        apply();
        if (document.readyState === 'complete' && document.querySelector(RESULTS)) settle();
      });
      observer.observe(document, { childList: true, subtree: true });
      document.addEventListener('DOMContentLoaded', apply, { once: true });
      window.addEventListener('load', () => setTimeout(settle, 600), { once: true });
      apply();
    })();
    """#
}
