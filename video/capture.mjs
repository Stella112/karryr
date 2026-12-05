// Captures the footage for the demo video: the live KARRYR site and real explorer pages for real transactions.
// puppeteer-core drives the locally installed Chrome; every page gets a fixed wait (explorers keep sockets open).
// Basescan blocks automated browsers (Cloudflare) and is not used; Base and Unichain txs are shown on Blockscout.
import puppeteer from "puppeteer-core";
import fs from "node:fs";

const CHROME = "C:/Program Files/Google/Chrome/Application/chrome.exe";
const OUT = "public/shots";
const SITE = "https://karryr.vercel.app";
const BS_BASE = "https://base-sepolia.blockscout.com/tx/";
const BS_UNI = "https://unichain-sepolia.blockscout.com/tx/";
const LASNA = "https://lasna.reactscan.net/tx/";
const ALICE_AMZN = "0x7D916FAcC556F88F89a78c7e6AFD6F513F231d90";
const ALICE_GOOG = "0x11b4Ed7B64F8DED83d7E2481C6045f0f4F4f21dA";

// [name, url, {wait, full, scrollTo, height, prep}]
const shots = [
  ["site-hero", SITE + "/", { wait: 6000 }],
  ["site-full", SITE + "/", { wait: 6000, full: true }],
  ["dash-alice", `${SITE}/app?asset=kAMZN&addr=${ALICE_AMZN}`, { wait: 9000, full: true }],
  ["dash-goog", `${SITE}/app?asset=kGOOG&addr=${ALICE_GOOG}`, { wait: 9000, full: true }],
  ["dash-empty", `${SITE}/app?asset=kGOOG`, { wait: 8000, full: true, prep: "wallets" }],
  ["dash-connected", `${SITE}/app?asset=kGOOG`, { wait: 8000, full: true, prep: "connect" }],
  ["ledger", `${SITE}/ledger?asset=kGOOG`, { wait: 9000, full: true }],
  ["evidence", `${SITE}/evidence?asset=kGOOG`, { wait: 9000 }],
  ["issuer", `${SITE}/issuer?asset=kGOOG`, { wait: 9000, full: true }],
  // explorers: real transactions
  ["x-uni-alice-paid", BS_UNI + "0x9e4e97a5e7bc607f493d8b71a30b5a3bd8fa63591282eb545ca8892b4fe12008", { wait: 14000, full: true }],
  ["x-base-bob-paid", BS_BASE + "0xaa4459326a3624c0bddb35b4e6a89b7dfcb8fc44f2c172b1d8751053951a67e2", { wait: 14000, full: true }],
  ["x-lasna-div", LASNA + "0x5029c81c5757a1b1c111b69047d559eaebe90a7b5618af6fd97886b96503db6b", { wait: 9000, full: true }],
  ["x-base-naive-liq", BS_BASE + "0xd75c512146b39d21ed04bdb330de382d0777f3adfa8929cdcdded229caba0950", { wait: 14000 }],
  ["x-base-burn", BS_BASE + "0xe34f3f768671a46ab45175457e1306a37e650c93abd6d6a27b87388281ef59b5", { wait: 14000 }],
  ["x-lasna-mintreq", LASNA + "0x94052bc01ca3cc50f30b707e512fb61454880c8ce925f3147cb2093414d3495b", { wait: 9000, full: true }],
  ["x-uni-mint", BS_UNI + "0x0ae34a92ff0763e00c0a8d335314f0850afd484366cd39869177cc277d460861", { wait: 14000 }],
  ["x-base-exploit", BS_BASE + "0x421a737561d14fddfc68481c991480c583657cfe23b46000c0f53c987182a07f", { wait: 14000, full: true }],
  ["x-base-freeze", BS_BASE + "0x407e7e72edb229eb0235d2ba80a03014d6b26a8523a618986ef24b41ecabd812", { wait: 14000 }],
  ["x-uni-freeze", BS_UNI + "0x9a1b14feb698b12ece29769c64e2b56baead3edbcfacecc7cf202677f7a9328d", { wait: 14000 }],
  // holder-side features (real txs)
  ["x-base-crossrepay", BS_BASE + "0xa60d58a8d5e1fcc6549f2c95c0c6f35cf7c6e48719f72395ea95d3735520a20f", { wait: 14000, full: true }],
  ["x-base-reinvest", BS_BASE + "0xce64304e41c3ba8916dab9bad6ac269bbe08881df083fe9ae2e44551232b526d", { wait: 14000, full: true }],
  ["x-base-exdiv", BS_BASE + "0xc9fcff378d06a39b4eb2e159d12e1ef93a0df414aeaf309725ba335f7c0be6d9", { wait: 14000, full: true }],
  ["x-base-hana-sell", BS_BASE + "0xa58483d03c4d6bfb70d0e52b5c0e3225a0c9c4527dc106c577abb86e37bdea14", { wait: 14000, full: true }],
  ["x-base-fay-vault", BS_BASE + "0xb604776e0feb45a1ee5469db7800fa3168402cd74b9b9d4feeeb27c014386776", { wait: 14000, full: true }],
  ["x-base-ratelock", BS_BASE + "0x2f1cfd545efdc936b3aa6449ab9d94a05680f86c4f117ea5f36e8d49fe6419c0", { wait: 14000, full: true }],
  ["x-uni-reserved", BS_UNI + "0x7634f6b0ff74880d4bdb3fa8f0e374a746db926c50287c2092366d91e0c5c3b4", { wait: 14000, full: true }],
  ["x-base-recover", BS_BASE + "0x1ffff1546113ebbe02c807bee9f5e0ec8937807c78f4e9a226e9d3432a5f3399", { wait: 14000, full: true }],
];

const only = process.argv.slice(2);
fs.mkdirSync(OUT, { recursive: true });
const browser = await puppeteer.launch({ executablePath: CHROME, headless: true, args: ["--hide-scrollbars"] });
for (const [name, url, o] of shots) {
  if (only.length && !only.includes(name)) continue;
  const page = await browser.newPage();
  await page.setViewport({ width: 1920, height: 1080, deviceScaleFactor: 1 });
  try {
    await page.goto(url, { waitUntil: "domcontentloaded", timeout: 60000 });
    await new Promise((r) => setTimeout(r, o.wait));
    if (o.prep === "connect") {
      // a test wallet announces itself and returns the demo's Alice as its account, so the connected view renders
      await page.evaluate((who) => {
        const icon = "data:image/svg+xml;base64," + btoa('<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32"><rect width="32" height="32" rx="7" fill="#f6851b"/></svg>');
        const prov = { request: async ({ method }) => (method === "eth_requestAccounts" || method === "eth_accounts" ? [who] : method === "eth_chainId" ? "0x14a34" : null), on() {}, removeListener() {} };
        window.dispatchEvent(new CustomEvent("eip6963:announceProvider", { detail: Object.freeze({ info: { uuid: crypto.randomUUID(), name: "MetaMask", icon, rdns: "io.metamask" }, provider: prov }) }));
      }, ALICE_GOOG);
      await new Promise((r) => setTimeout(r, 500));
      await page.evaluate(() => [...document.querySelectorAll("button")].find((b) => b.textContent.trim() === "Connect wallet")?.click());
      await new Promise((r) => setTimeout(r, 800));
      await page.evaluate(() => [...document.querySelectorAll("button")].find((b) => b.textContent.trim() === "MetaMask")?.click());
      await new Promise((r) => setTimeout(r, 12000));
    }
    if (o.prep === "wallets") {
      // two wallets announce themselves (EIP-6963), then open the picker: shows the multi-wallet chooser
      await page.evaluate(() => {
        const icon = (c) => "data:image/svg+xml;base64," + btoa(`<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32"><rect width="32" height="32" rx="7" fill="${c}"/></svg>`);
        const prov = { request: async ({ method }) => (method === "eth_accounts" ? [] : "0x14a34"), on() {}, removeListener() {} };
        for (const [n, r, c] of [["MetaMask", "io.metamask", "#f6851b"], ["Zerion", "io.zerion.wallet", "#2962ef"], ["Rabby", "io.rabby", "#7084ff"]])
          window.dispatchEvent(new CustomEvent("eip6963:announceProvider", { detail: Object.freeze({ info: { uuid: crypto.randomUUID(), name: n, icon: icon(c), rdns: r }, provider: prov }) }));
      });
      await new Promise((r) => setTimeout(r, 500));
      await page.evaluate(() => [...document.querySelectorAll("button")].find((b) => b.textContent.trim() === "Connect wallet")?.click());
      await new Promise((r) => setTimeout(r, 1200));
    }
    // hide cookie banners in the picture (nothing is accepted)
    await page.addStyleTag({ content: "[id*=cookie i],[class*=cookie i],[class*=consent i]{display:none!important}" }).catch(() => {});
    await page.screenshot({ path: `${OUT}/${name}.png`, fullPage: !!o.full });
    console.log("ok", name);
  } catch (e) {
    console.log("FAIL", name, String(e).split("\n")[0]);
  }
  await page.close();
}
await browser.close();
