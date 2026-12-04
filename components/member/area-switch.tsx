import { showAreaSwitch } from "@/lib/app-area";
import { inShell, isCoachHere, isMemberHere } from "@/lib/app-area-server";

/**
 * Decision 127 (b): the one-tap Member / Coach switch. Inside the native shell
 * only, and only for an account that is both a member and a coach here. The
 * link carries ?area= so the device remembers the side before it lands.
 * Server component: the shell check is the user agent, so nothing flashes.
 */
export default async function AreaSwitch({ current }: { current: "member" | "coach" }) {
  const shell = inShell();
  if (!shell) return null;
  const [member, coach] = await Promise.all([
    current === "member" ? Promise.resolve(true) : isMemberHere(),
    current === "coach" ? Promise.resolve(true) : isCoachHere(),
  ]);
  if (!showAreaSwitch({ shell, member, coach })) return null;
  const seg = "flex-1 rounded-full py-2 text-center text-[14px] font-medium";
  return (
    <nav data-testid="area-switch" aria-label="Switch between Member and Coach"
         className="m-card mt-4 flex gap-1 p-1">
      {current === "member"
        ? <span className={seg} style={{ background: "var(--accent-solid)", color: "var(--accent-on-solid)" }}>Member</span>
        : <a href="/?area=member" className={`${seg} m-press text-ink-2`}>Member</a>}
      {current === "coach"
        ? <span className={seg} style={{ background: "var(--accent-solid)", color: "var(--accent-on-solid)" }}>Coach</span>
        : <a href="/instructor?area=coach" className={`${seg} m-press text-ink-2`}>Coach</a>}
    </nav>
  );
}
