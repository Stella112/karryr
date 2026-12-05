import Link from "next/link";

export function Nav({ app = false }: { app?: boolean }) {
  return (
    <header className="sticky top-0 z-20 border-b border-black/5 bg-[#f4f3ef]/80 backdrop-blur">
      <div className="mx-auto flex max-w-6xl items-center gap-6 px-6 py-4">
        <Link href="/" className="flex items-center gap-2 font-semibold tracking-tight text-[#16181d]">
          <span className="flex h-7 w-7 items-center justify-center rounded-lg bg-[#16181d] text-xs text-white">K</span>
          KARRYR
        </Link>
        <nav className="ml-auto flex items-center gap-5 text-sm text-black/60">
          {!app && <Link href="/#how" className="hidden hover:text-black sm:inline">How it works</Link>}
          <Link href="/ledger" className="hover:text-black">Advanced</Link>
          {app ? (
            <>
              <Link href="/" className="hover:text-black">About</Link>
              <Link href="/app" className="rounded-full bg-[#16181d] px-4 py-2 font-medium text-white hover:bg-black">My dashboard</Link>
            </>
          ) : (
            <Link href="/app" className="rounded-full bg-[#16181d] px-4 py-2 font-medium text-white hover:bg-black">Open dashboard</Link>
          )}
        </nav>
      </div>
    </header>
  );
}

export function Footer() {
  return (
    <footer className="border-t border-black/5 bg-[#f4f3ef]">
      <div className="mx-auto flex max-w-6xl flex-col gap-2 px-6 py-10 text-sm text-black/50 md:flex-row md:justify-between">
        <p>KARRYR · test networks only, play money · built for the Reactive Omni Buildathon</p>
        <p className="flex gap-4">
          <a href="https://github.com/Stella112/karryr" className="hover:text-black">GitHub</a>
          <Link href="/evidence" className="hover:text-black">Evidence</Link>
          <Link href="/ledger" className="hover:text-black">Advanced</Link>
        </p>
      </div>
    </footer>
  );
}
