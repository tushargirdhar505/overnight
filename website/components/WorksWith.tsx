export function WorksWith() {
  return (
    <div className="border-y border-line">
      <div className="mx-auto flex max-w-[1200px] flex-wrap items-center justify-center gap-x-10 gap-y-3 px-5 py-7 text-[14px] text-ink-3">
        <span>Works with</span>
        <span className="font-wide text-[17px] font-bold tracking-[-0.02em] text-ink">Claude Code</span>
        <span className="font-wide text-[17px] font-bold tracking-[-0.02em] text-ink">Codex CLI</span>
        <span className="font-wide text-[17px] font-bold tracking-[-0.02em] text-ink">Codex in ChatGPT</span>
      </div>
    </div>
  );
}
