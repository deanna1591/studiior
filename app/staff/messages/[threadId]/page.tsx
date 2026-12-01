import Link from "next/link";
import { isDeskUp } from "@/lib/auth";
import { staffScreen } from "@/lib/screen";
import { AppShell, Denied } from "@/components/ui";
import { fmtDayLong, fmtTime } from "@/lib/time";
import MessageThread, { type ThreadMessage } from "@/components/messages/bubble";
import StaffReply from "../reply";
import DeleteConversation from "./delete";

export const dynamic = "force-dynamic";

/**
 * Decision 89 — one thread. The header carries the facts a studio wants while
 * replying (plan, an unpaid booking, their next class); the exchange and a reply
 * box sit below. Opening the thread marks it read.
 */
export default async function Thread({ params }: { params: { threadId: string } }) {
  const screen = await staffScreen("/messages");
  if (screen.gate) return screen.gate;
  const { ctx, supabase, shell } = screen;
  if (!isDeskUp(ctx.role)) {
    return <AppShell {...shell} title="Messages"><Denied what="messages" role={ctx.role} /></AppShell>;
  }

  const { data } = await supabase.rpc("staff_message_thread", { p_thread_id: params.threadId });
  const t = data as ThreadDetail | null;
  if (!t?.ok) {
    return (
      <AppShell {...shell} title="Messages">
        <Link href="/messages" className="text-[13px] text-ink-2 underline">← Messages</Link>
        <p className="mt-4 text-[13px] text-ink-2">That thread could not be opened.</p>
      </AppShell>
    );
  }

  // Opening marks it read.
  await supabase.rpc("staff_mark_thread_read", { p_thread_id: params.threadId });

  // The studio accent — the staff app is otherwise unthemed, but the studio's
  // own bubbles carry its accent (Decision 89 (a)), the same as the member side.
  const { data: st } = await supabase.from("studios").select("accent_color").eq("id", ctx.studioId).maybeSingle();

  // Sign the attachments (the private message-attachments bucket) into a
  // path→url map, one wave.
  const signedUrls: Record<string, string> = {};
  await Promise.all((t.messages ?? []).map(async (m) => {
    if (!m.attachment_path) return;
    const { data: s } = await supabase.storage.from("message-attachments").createSignedUrl(m.attachment_path, 3600);
    if (s?.signedUrl) signedUrls[m.attachment_path] = s.signedUrl;
  }));

  // Decision 125 (3): above the first website message, what the form gave and
  // the page it came from; an email reply is marked "By email".
  const firstWebsite = (t.messages ?? []).find((m) => m.source === "website")?.id ?? null;
  const msgs: ThreadMessage[] = (t.messages ?? []).map((m) => ({
    id: m.id, sender_kind: m.sender_kind, body: m.body, created_at: m.created_at,
    attachment_path: m.attachment_path, attachment_name: m.attachment_name, attachment_mime: m.attachment_mime,
    preface: m.id === firstWebsite ? <WebsiteDetails m={m} />
      : m.source === "website" ? <SourceTag text="From website" />
      : m.source === "email" ? <SourceTag text="By email" />
      : null,
  }));
  const next = t.next_booking;
  const firstName = (t.member_name || "").trim().split(/\s+/)[0] || "this member";

  return (
    <AppShell {...shell} title="Messages">
      <Link href="/messages" className="text-[13px] text-ink-2 underline">← Messages</Link>

      <div className="mt-3 max-w-2xl rounded border border-line bg-surface px-4 py-3">
        <Link href={`/members/${t.member_id}`} className="text-[15px] font-semibold text-ink underline underline-offset-2">
          {t.member_name}
        </Link>
        <div className="mt-1.5 flex flex-wrap items-center gap-2">
          {t.plan_name && (
            <span className="rounded px-1.5 py-0.5 text-[11px]" style={{ background: "var(--accent-chip)", color: "var(--ink)" }}>
              {t.plan_name}
            </span>
          )}
          {t.has_unpaid_booking && (
            <span className="rounded px-1.5 py-0.5 text-[11px]" style={{ background: "var(--coral-tint)", color: "var(--ink)" }}>
              Unpaid booking
            </span>
          )}
        </div>
        {next && (
          <p className="mt-1.5 text-[12px] text-ink-2">
            Next booking: {next.class_name}, {fmtDayLong(next.starts_at, ctx.timeZone)} · {fmtTime(next.starts_at, ctx.timeZone, ctx.timeFormat)}
          </p>
        )}
        <DeleteConversation threadId={params.threadId} firstName={firstName} />
      </div>

      <div className="mt-4 max-w-2xl">
        <MessageThread messages={msgs} tz={ctx.timeZone} timeFormat={ctx.timeFormat}
                       accent={st?.accent_color ?? null} signedUrls={signedUrls} />
      </div>

      <div className="mt-4 max-w-2xl">
        <StaffReply studioId={ctx.studioId} threadId={params.threadId} />
      </div>
    </AppShell>
  );
}

function SourceTag({ text }: { text: string }) {
  return <span className="rounded px-1.5 py-0.5 text-[11px] font-semibold"
               style={{ background: "var(--accent-chip, var(--lime-tint))", color: "var(--ink)" }}>{text}</span>;
}

function WebsiteDetails({ m }: { m: ThreadDetail["messages"][number] }) {
  return (
    <div className="max-w-[80%] rounded-lg border border-line bg-surface px-3 py-2 text-[12px] leading-[18px] text-ink"
         data-testid="website-details">
      <SourceTag text="From website" />
      <dl className="mt-1.5 grid grid-cols-[auto_1fr] gap-x-3 gap-y-0.5">
        <dt className="text-ink-2">Name</dt><dd className="break-words">{m.given_name ?? "Not given"}</dd>
        <dt className="text-ink-2">Email</dt>
        <dd className="break-all">{m.given_email ? <a className="underline" href={`mailto:${m.given_email}`}>{m.given_email}</a> : "Not given"}</dd>
        <dt className="text-ink-2">Phone</dt>
        <dd className="break-words">{m.given_phone ? <a className="underline" href={`tel:${m.given_phone.replace(/[^0-9+]/g, "")}`}>{m.given_phone}</a> : "Not given"}</dd>
        <dt className="text-ink-2">Page</dt>
        <dd className="break-all">{m.page_url
          ? <a className="underline" href={m.page_url} target="_blank" rel="noopener noreferrer">{m.page_url}</a>
          : "Not given"}</dd>
      </dl>
    </div>
  );
}

type ThreadDetail = {
  ok: boolean;
  member_id: string;
  member_name: string;
  plan_name: string | null;
  has_unpaid_booking: boolean;
  next_booking: { class_name: string; starts_at: string } | null;
  messages: {
    id: string; sender_kind: "member" | "staff"; sender_name: string | null;
    body: string; created_at: string; attachment_path: string | null;
    attachment_name: string | null; attachment_mime: string | null;
    source?: "app" | "website" | "email";
    page_url?: string | null; given_name?: string | null;
    given_email?: string | null; given_phone?: string | null;
  }[];
};
