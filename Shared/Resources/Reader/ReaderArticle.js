// Finds the article on a page and returns a clean copy of it for Reader Mode.
// Runs in Capri's own world, so the page can't see or change it. It never touches the page.
(minimumLength, onlyChecks) => {
  const text = (node) => (node.textContent || "").replace(/\s+/g, " ").trim();
  const names = (element) => `${element.id} ${element.getAttribute("class") || ""}`;
  const junk = /(^|[\s_-])(ad|ads|advert|banner|breadcrumbs?|comments?|cookie|footer|masthead|menu|modal|nav|newsletter|outbrain|pagination|popup|promo|recirc|related|share|sharing|sidebar|signup|skip|social|sponsor|subscribe|taboola|toolbar|widget)([\s_-]|$)/i;
  const content = /(article|body|content|entry|main|post|story|text)/i;
  const dropped = new Set(["script", "style", "noscript", "template", "nav", "aside", "footer", "form", "button",
    "input", "select", "textarea", "iframe", "object", "embed", "svg", "canvas", "dialog", "link", "meta"]);

  // Text in here is about the site, not the story. Cookie notices can be longer than the story.
  const outside = 'nav, aside, footer, form, dialog, [role="dialog"], [aria-modal="true"], '
    + ["cookie", "consent", "onetrust", "gdpr", "comments"].map((n) => `[id*="${n}" i], [class*="${n}" i]:not(html, body, article, main)`).join(", ");

  const isHidden = (element) => {
    if (element.hidden || element.getAttribute("aria-hidden") === "true") return true;
    const style = getComputedStyle(element);
    return style.display === "none" || style.visibility === "hidden";
  };
  const isJunk = (element) => dropped.has(element.localName) || element.getAttribute("role") === "navigation"
    || element.getAttribute("role") === "complementary"
    || (junk.test(names(element)) && !["article", "main", "body", "html"].includes(element.localName)
        && element.querySelectorAll("p").length < 5);
  const linkShare = (element) => {
    const all = text(element).length;
    if (!all) return 0;
    let links = 0;
    for (const link of element.querySelectorAll("a")) links += text(link).length;
    return links / all;
  };

  // A site's front page lists stories; it isn't one.
  if (onlyChecks && location.pathname === "/") return false;

  // Paragraphs vote for what contains them: the parent fully, the grandparent by half.
  const scores = new Map();
  for (const paragraph of document.querySelectorAll("p, pre, blockquote, div > br")) {
    const block = paragraph.localName === "br" ? paragraph.parentElement : paragraph;
    const words = text(block);
    if (words.length < 25 || block.closest(outside) || !block.getClientRects().length || isHidden(block)) continue;
    if (paragraph !== block && scores.has(block)) continue;
    const score = 1 + (words.match(/[,،、，]/g) || []).length + Math.min(words.length / 100, 3);
    const first = paragraph === block ? block.parentElement : block;
    for (const [element, share] of [[first, 1], [first?.parentElement, 0.5], [first?.parentElement?.parentElement, 0.2]]) {
      if (element && element !== document.documentElement) scores.set(element, (scores.get(element) || 0) + score * share);
    }
  }
  let best = null, bestScore = 0;
  for (const [element, votes] of scores) {
    let score = votes * (1 - linkShare(element));
    if (element.localName === "article" || element.getAttribute("itemprop") === "articleBody") score *= 1.4;
    else if (content.test(names(element))) score *= 1.15;
    if (junk.test(names(element))) score *= 0.3;
    if (score > bestScore) [best, bestScore] = [element, score];
  }
  if (!best || best === document.body && text(best).length < minimumLength) return null;

  // An article split over sections has its best part inside a larger whole.
  for (let parent = best.parentElement; parent && parent !== document.body; parent = parent.parentElement) {
    const inside = text(best).length;
    if (parent.localName === "article" || (text(parent).length > inside * 1.3 && linkShare(parent) < 0.2
        && [...parent.children].filter((child) => (scores.get(child) || 0) > bestScore * 0.2).length > 1)) best = parent;
  }

  // Enough to know whether to offer Reader Mode, without making the copy.
  if (onlyChecks) return text(best).length >= minimumLength && linkShare(best) < 0.5;

  const escape = (string) => string.replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]);
  const address = (value) => {
    try {
      const url = new URL(value, document.baseURI);
      return ["http:", "https:"].includes(url.protocol) || url.href.startsWith("data:image/") ? url.href : null;
    } catch { return null; }
  };
  // Pictures that load late keep their real address elsewhere.
  const picture = (image) => {
    const sets = [image.getAttribute("srcset"), image.dataset.srcset,
      ...[...(image.closest("picture")?.querySelectorAll("source") || [])].map((s) => s.srcset || s.dataset.srcset)];
    if (image.currentSrc && !image.currentSrc.startsWith("data:")) return address(image.currentSrc);
    const lazy = image.dataset.src || image.dataset.original || image.dataset.lazySrc;
    if (lazy) return address(lazy);
    for (const set of sets) {
      const last = set?.trim().split(/\s*,\s+/).pop()?.split(/\s+/)[0];
      if (last) return address(last);
    }
    return image.getAttribute("src") ? address(image.getAttribute("src")) : null;
  };

  const kept = new Set(["p", "h2", "h3", "h4", "h5", "h6", "ul", "ol", "li", "blockquote", "pre", "code", "em", "strong",
    "b", "i", "u", "s", "sub", "sup", "mark", "small", "q", "cite", "abbr", "kbd", "samp", "var", "time", "del", "ins",
    "figure", "figcaption", "table", "thead", "tbody", "tfoot", "tr", "th", "td", "caption", "dl", "dt", "dd", "ruby", "rt", "rp"]);
  const blocks = new Set(["p", "div", "section", "article", "ul", "ol", "blockquote", "pre", "figure", "table", "dl",
    "h1", "h2", "h3", "h4", "h5", "h6", "header", "main", "picture", "hr"]);

  const title = document.querySelector('meta[property="og:title"]')?.content?.trim()
    || (document.querySelectorAll("h1").length === 1 && text(document.querySelector("h1"))) || document.title.trim();
  const isTitle = (element) => {
    const heading = text(element).toLowerCase();
    return heading.length > 0 && (title.toLowerCase().startsWith(heading) || heading.startsWith(title.toLowerCase()));
  };

  // Writes the copy as text from a short list of tags and attributes, so nothing else can come along.
  let length = 0;
  const seenPictures = new Set();
  const write = (node, depth) => {
    if (node.nodeType === Node.TEXT_NODE) {
      length += node.data.trim().length;
      return escape(node.data);
    }
    if (node.nodeType !== Node.ELEMENT_NODE || depth > 60) return "";
    const tag = node.localName;
    if (isJunk(node) || isHidden(node) && tag !== "img") return "";
    if (tag === "br" || tag === "hr") return `<${tag}>`;
    if (tag === "img") {
      const source = picture(node);
      const isTiny = node.naturalWidth > 0 && (node.naturalWidth < 60 || node.naturalHeight < 40);
      if (!source || isTiny || seenPictures.has(source)) return "";
      seenPictures.add(source);
      return `<img src="${escape(source)}" alt="${escape(node.alt || "")}">`;
    }
    if (["h1", "h2"].includes(tag) && isTitle(node)) return "";
    if (["ul", "ol", "div", "section"].includes(tag) && node !== best && linkShare(node) > 0.6
        && node.querySelectorAll("a").length > 2) return "";
    const inner = [...node.childNodes].map((child) => write(child, depth + 1)).join("");
    if (!inner.trim()) return "";
    if (tag === "a") {
      const target = address(node.getAttribute("href") || "");
      return target && !target.startsWith("data:") ? `<a href="${escape(target)}">${inner}</a>` : inner;
    }
    if (tag === "h1") return `<h2>${inner}</h2>`;
    if (tag === "td" || tag === "th") {
      const spans = ["colspan", "rowspan"].map((n) => [n, parseInt(node.getAttribute(n))]).filter(([, v]) => v > 1 && v < 100);
      return `<${tag}${spans.map(([n, v]) => ` ${n}="${v}"`).join("")}>${inner}</${tag}>`;
    }
    if (kept.has(tag)) return `<${tag}>${inner}</${tag}>`;
    // Other elements give way to what is in them. One that only holds text was a paragraph.
    const isParagraph = ["div", "section"].includes(tag) && ![...node.children].some((child) => blocks.has(child.localName));
    return isParagraph ? `<p>${inner}</p>` : inner;
  };
  const html = write(best, 0);
  if (length < minimumLength) return null;

  const meta = (...keys) => keys.map((key) => document.querySelector(`meta[name="${key}"], meta[property="${key}"]`)?.content?.trim())
    .find((value) => value && !/^https?:/.test(value)) || "";
  const direction = getComputedStyle(best).direction;
  return {
    title, html, length, direction,
    language: best.closest("[lang]")?.lang || "",
    byline: (meta("author", "article:author", "parsely-author") || text(document.querySelector('[rel="author"], [itemprop="author"]') || document.createElement("i"))).slice(0, 120),
    site: (meta("og:site_name") || location.hostname.replace(/^www\./, "")).slice(0, 80),
  };
}
