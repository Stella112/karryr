"use client";

import { useEffect, useState } from "react";
import { useRouter } from "next/navigation";
import { parseAbi, parseUnits } from "viem";
import { useAccount, useConnect, useSwitchChain, useWriteContract } from "wagmi";
import { injected } from "wagmi/connectors";
import { Wallet } from "@/lib/wallet";

const BASE = 84532;
const UNI = 1301;
const EXPL: Record<number, string> = { [BASE]: "https://sepolia.basescan.org", [UNI]: "https://sepolia.uniscan.xyz" };
const bridgeAbi = parseAbi(["function bridge(uint256 amountRaw, uint256 dstChainId, address recipient) returns (bytes32)"]);
const payoutAbi = parseAbi(["function setPayTo(address destination)"]);
const mandatesAbi = parseAbi(["function setMandate(uint16 repayBps, uint16 reinvestBps, uint16 savingsBps, address savingsTo)", "function clearMandate()"]);
const ZERO = "0x0000000000000000000000000000000000000000";

/* ------------------------------------------------------------------ address bar */

export function AddressBar(props: { assets: string[]; asset: string; addr: string }) {
  return (
    <Wallet>
      <Bar {...props} />
    </Wallet>
  );
}

function Bar({ assets, asset, addr }: { assets: string[]; asset: string; addr: string }) {
  const router = useRouter();
  const { address, isConnected } = useAccount();
  const { connect, error } = useConnect();
  const [text, setText] = useState(addr);
  const [noWallet, setNoWallet] = useState(false);
  const go = (a: string, s = asset) => router.push(`/app?asset=${s}${a ? `&addr=${a}` : ""}`);

  // when a wallet connects, show that wallet
  useEffect(() => {
    if (isConnected && address && address.toLowerCase() !== addr.toLowerCase()) go(address);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [isConnected, address]);

  return (
    <div className="rounded-3xl border border-black/5 bg-white p-4 md:p-5">
      <div className="flex flex-col gap-3 md:flex-row md:items-center">
        <label className="flex items-center gap-2 text-sm text-black/50">
          Stock
          <select
            value={asset}
            onChange={(e) => go(addr, e.target.value)}
            className="rounded-full border border-black/10 bg-[#f4f3ef] px-3 py-2 font-medium text-[#16181d]"
          >
            {assets.map((a) => (
              <option key={a}>{a}</option>
            ))}
          </select>
        </label>
        <form
          className="flex flex-1 gap-2"
          onSubmit={(e) => {
            e.preventDefault();
            go(text.trim());
          }}
        >
          <input
            value={text}
            onChange={(e) => setText(e.target.value)}
            placeholder="Paste a wallet address (0x…)"
            className="min-w-0 flex-1 rounded-full border border-black/10 bg-[#f4f3ef] px-4 py-2 font-mono text-sm outline-none focus:border-black/30"
          />
          <button className="rounded-full border border-black/15 px-4 py-2 text-sm font-medium hover:border-black/30">Look up</button>
        </form>
        {isConnected ? (
          <span className="rounded-full bg-emerald-50 px-4 py-2 text-sm text-emerald-800">● {address?.slice(0, 6)}…{address?.slice(-4)}</span>
        ) : (
          <button
            onClick={() => {
              if (!(window as unknown as { ethereum?: unknown }).ethereum) return setNoWallet(true);
              connect({ connector: injected() });
            }}
            className="rounded-full bg-[#16181d] px-5 py-2 text-sm font-medium text-white hover:bg-black"
          >
            Connect wallet
          </button>
        )}
      </div>
      {noWallet && <p className="mt-3 text-sm text-rose-600">No wallet found in this browser. Install MetaMask (or another browser wallet), then reload.</p>}
      {error && <p className="mt-3 text-sm text-rose-600">{error.message.split("\n")[0]}</p>}
    </div>
  );
}

/* ------------------------------------------------------------------ actions */

type Side = { stock: `0x${string}`; bridge: `0x${string}`; payout: `0x${string}` };
type Props = { symbol: string; base: Side; uni: Side; mandates?: `0x${string}`; mult: bigint };

export function ActionCards(props: Props) {
  return (
    <Wallet>
      <Cards {...props} />
    </Wallet>
  );
}

function Cards({ symbol, base, uni, mandates, mult }: Props) {
  const { address, isConnected, chainId } = useAccount();
  const { switchChain } = useSwitchChain();
  const { writeContract, data: hash, error, isPending } = useWriteContract();
  const [from, setFrom] = useState(BASE);
  const [amount, setAmount] = useState("10");
  const [dest, setDest] = useState("");
  const [sentOn, setSentOn] = useState(BASE);

  if (!isConnected)
    return <p className="rounded-3xl border border-dashed border-black/10 bg-white/60 p-6 text-black/50">Connect your wallet (top of the page) to move shares or change where your dividends go.</p>;

  const need = (c: number, run: () => void) => {
    setSentOn(c);
    if (chainId !== c) return switchChain({ chainId: c });
    run();
  };
  const side = from === BASE ? base : uni;
  const other = from === BASE ? "Unichain" : "Base";
  // the screen shows shares after splits; the bridge takes the underlying raw amount
  const rawOf = (s: string) => (parseUnits(s || "0", 18) * 10n ** 18n) / (mult || 10n ** 18n);

  return (
    <div className="grid gap-4 md:grid-cols-3">
      <Card t="Move shares to the other chain" b={`Send ${symbol} from one blockchain to the other. KARRYR delivers them in about 40 seconds and keeps counting you for dividends on the way.`}>
        <div className="flex gap-2">
          <Seg on={from === BASE} onClick={() => setFrom(BASE)}>From Base</Seg>
          <Seg on={from === UNI} onClick={() => setFrom(UNI)}>From Unichain</Seg>
        </div>
        <label className="mt-3 block text-sm text-black/50">
          How many shares
          <input value={amount} onChange={(e) => setAmount(e.target.value)} inputMode="decimal" className="mt-1 w-full rounded-2xl border border-black/10 bg-[#f4f3ef] px-4 py-2 text-[#16181d]" />
        </label>
        <Btn
          disabled={isPending}
          onClick={() => need(from, () => writeContract({ chainId: from, address: side.bridge, abi: bridgeAbi, functionName: "bridge", args: [rawOf(amount), BigInt(from === BASE ? UNI : BASE), address!] }))}
        >
          {chainId !== from ? `Switch wallet to ${from === BASE ? "Base" : "Unichain"}` : `Move to ${other}`}
        </Btn>
      </Card>

      <Card t="Send my dividends somewhere else" b="Choose a different wallet (for example your savings wallet) to receive your dividends on this chain. Leave empty to receive them yourself.">
        <div className="flex gap-2">
          <Seg on={from === BASE} onClick={() => setFrom(BASE)}>On Base</Seg>
          <Seg on={from === UNI} onClick={() => setFrom(UNI)}>On Unichain</Seg>
        </div>
        <input value={dest} onChange={(e) => setDest(e.target.value)} placeholder="0x… (empty = me)" className="mt-3 w-full rounded-2xl border border-black/10 bg-[#f4f3ef] px-4 py-2 font-mono text-sm text-[#16181d]" />
        <Btn
          disabled={isPending}
          onClick={() => need(from, () => writeContract({ chainId: from, address: side.payout, abi: payoutAbi, functionName: "setPayTo", args: [(dest.trim() || ZERO) as `0x${string}`] }))}
        >
          {chainId !== from ? `Switch wallet to ${from === BASE ? "Base" : "Unichain"}` : "Save"}
        </Btn>
      </Card>

      <Card t="Use dividends to repay my loan" b="If you borrowed on Aave (Base), KARRYR can send every dividend straight to your loan. You can turn it off any time.">
        {mandates ? (
          <div className="mt-auto flex gap-2">
            <Btn disabled={isPending} onClick={() => need(BASE, () => writeContract({ chainId: BASE, address: mandates, abi: mandatesAbi, functionName: "setMandate", args: [10000, 0, 0, ZERO] }))}>
              {chainId !== BASE ? "Switch wallet to Base" : "Turn on"}
            </Btn>
            <Btn ghost disabled={isPending} onClick={() => need(BASE, () => writeContract({ chainId: BASE, address: mandates, abi: mandatesAbi, functionName: "clearMandate" }))}>
              Turn off
            </Btn>
          </div>
        ) : (
          <p className="text-sm text-black/40">Not available for this stock.</p>
        )}
      </Card>

      {(hash || error || isPending) && (
        <div className="md:col-span-3 rounded-3xl border border-black/5 bg-white p-5 text-sm">
          {isPending && <p className="text-black/60">Waiting for you to approve in your wallet…</p>}
          {hash && (
            <p className="text-emerald-800">
              Sent ✓{" "}
              <a className="underline" href={`${EXPL[sentOn]}/tx/${hash}`} target="_blank">
                view transaction
              </a>
              . Refresh this page in a minute to see the result.
            </p>
          )}
          {error && <p className="text-rose-600">{error.message.split("\n")[0]}</p>}
        </div>
      )}
    </div>
  );
}

function Card({ t, b, children }: { t: string; b: string; children: React.ReactNode }) {
  return (
    <div className="flex flex-col rounded-3xl border border-black/5 bg-white p-6">
      <p className="font-semibold">{t}</p>
      <p className="mb-4 mt-1 text-sm leading-relaxed text-black/50">{b}</p>
      {children}
    </div>
  );
}
function Seg({ on, onClick, children }: { on: boolean; onClick: () => void; children: React.ReactNode }) {
  return (
    <button type="button" onClick={onClick} className={`flex-1 rounded-full px-3 py-1.5 text-sm ${on ? "bg-[#16181d] text-white" : "bg-[#f4f3ef] text-black/60"}`}>
      {children}
    </button>
  );
}
function Btn({ children, onClick, disabled, ghost }: { children: React.ReactNode; onClick: () => void; disabled?: boolean; ghost?: boolean }) {
  return (
    <button
      type="button"
      disabled={disabled}
      onClick={onClick}
      className={`mt-4 w-full rounded-full px-4 py-2.5 text-sm font-medium disabled:opacity-50 ${ghost ? "border border-black/15" : "bg-[#16181d] text-white hover:bg-black"}`}
    >
      {children}
    </button>
  );
}
