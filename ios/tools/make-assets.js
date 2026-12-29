// Makes the app's icons from the website's, so both always look the same. Usage: node ios/tools/make-assets.js   (needs Playwright)
const { chromium } = require('playwright'), fs = require('fs'), path = require('path');
const root = path.join(__dirname, '..', '..'), out = path.join(__dirname, '..', 'Shared', 'Assets.xcassets');
const html = fs.readFileSync(path.join(root, 'index.html'), 'utf8');
const names = ['groceries', 'eating', 'drinks', 'hotel', 'shopping', 'clothes', 'subscriptions', 'phone', 'health', 'car', 'travel', 'gift', 'baby', 'sparkle', 'bill', 'home', 'school', 'gym'];
const ICONS = eval(html.match(/const ICONS=(\[[\s\S]*?\n\]);/)[1]), TAG = html.match(/const TAG='(.*)';/)[1];
if (ICONS.length !== names.length) throw Error('The website has a different set of icons. Update the names above.');
const info = { info: { author: 'xcode', version: 1 } }, put = (f, x) => { fs.mkdirSync(path.dirname(f), { recursive: true }); fs.writeFileSync(f, typeof x === 'string' ? x : JSON.stringify(x, null, 2) + '\n') };
fs.rmSync(out, { recursive: true, force: true });
put(path.join(out, 'Contents.json'), info);
[...ICONS.map((x, i) => [names[i], x[2]]), ['tag', TAG]].forEach(([n, p]) => {
  const d = path.join(out, `cat-${n}.imageset`);
  put(path.join(d, 'icon.svg'), `<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#000000" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round">${p.replace(/currentColor/g, '#000000')}</svg>\n`);
  put(path.join(d, 'Contents.json'), { images: [{ filename: 'icon.svg', idiom: 'universal' }], ...info, properties: { 'preserves-vector-representation': true, 'template-rendering-intent': 'template' } });
});
put(path.join(__dirname, '..', 'Shared', 'CategoryRules.swift'), `// Made by tools/make-assets.js from the website's list. Don't edit by hand.
enum CategoryRules {
    /// The first pattern found in a category's name decides its icon.
    static let all: [(pattern: String, icon: String)] = [
${ICONS.map((x, i) => `        ("${x[0].source}", "cat-${names[i]}"),`).join('\n')}
    ]
}
`);
put(path.join(out, 'Launch.colorset', 'Contents.json'), { colors: [{ idiom: 'universal', color: { 'color-space': 'srgb', components: { red: '0x12', green: '0x11', blue: '0x18', alpha: '1.000' } } }], ...info });
(async () => {
  const b = await chromium.launch(), p = await b.newPage({ viewport: { width: 1024, height: 1024 } });
  // full square without transparency: the iPhone rounds the corners itself
  await p.setContent(`<style>body{margin:0}svg{display:block;width:1024px;height:1024px}</style>` + fs.readFileSync(path.join(root, 'icon.svg'), 'utf8').replace('rx="112"', ''));
  const d = path.join(out, 'AppIcon.appiconset');
  put(path.join(d, 'Contents.json'), { images: [{ filename: 'icon.png', idiom: 'universal', platform: 'ios', size: '1024x1024' }], ...info });
  await p.screenshot({ path: path.join(d, 'icon.png') });
  await b.close();
})();
