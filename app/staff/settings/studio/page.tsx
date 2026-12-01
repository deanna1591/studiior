import { isManagerUp } from "@/lib/auth";
import { staffScreen } from "@/lib/screen";
import { AppShell, Denied } from "@/components/ui";
import { staffMemberOrigin } from "@/lib/member-urls-server";
import OpeningHoursPanel from "../opening-hours";
import OpeningDatePanel from "../opening-date";
import LocationPanel from "../location-panel";
import StudioIdentityPanel from "../studio-identity";
import MessagesSettingPanel from "../messages";
import WebsiteChatPanel from "../website-chat";
import { CHAT_EMBED_HTML } from "@/lib/chat-embed-html";
import { configureChat } from "@/lib/chat-widget";
import InvoiceDetailsPanel from "../invoice-details";
import SettingsBack from "../back";
import SettingsSection from "@/components/staff/settings-section";
import SettingsSummaryRow from "@/components/staff/settings-summary";

export const dynamic = "force-dynamic";

/** Decision 71 — Studio group: identity, opening hours, self check-in, and the
 *  standalone check-in code and closures. */
export default async function StudioSettings() {
  const screen = await staffScreen("/settings");
  if (screen.gate) return screen.gate;
  const { ctx, supabase, shell } = screen;
  if (!isManagerUp(ctx.role)) {
    return <AppShell {...shell} title="Studio"><Denied what="Studio settings" role={ctx.role} /></AppShell>;
  }

  const today = new Date().toISOString().slice(0, 10);
  const [{ data: studio }, { data: settings }, { data: loc }, { count: closures }, { data: checks }] = await Promise.all([
    supabase.from("studios").select("name, slug, timezone, currency, country, contact_email").eq("id", ctx.studioId).maybeSingle(),
    supabase.from("studio_settings").select(`open_time, close_time, opened_on, messages_enabled, website_chat_enabled,
      invoice_registered_name, invoice_proprietor, invoice_tin, invoice_address, invoice_email,
      invoice_landline, invoice_mobile, invoice_atp_no, invoice_atp_date, invoice_series, invoice_vat_rate`).eq("studio_id", ctx.studioId).maybeSingle(),
    supabase.from("locations")
      .select("name, address, latitude, longitude, self_checkin_radius_m, self_checkin_accuracy_cap_m, self_checkin_requires_location")
      .eq("studio_id", ctx.studioId).eq("is_primary", true).maybeSingle(),
    supabase.from("studio_closures").select("id", { count: "exact", head: true }).eq("studio_id", ctx.studioId).gte("ends_on", today),
    supabase.rpc("public_schedule_checks_recent", { p_studio_id: ctx.studioId }),
  ]);
  type Check = { at: string; when: string; result: "ok" | "slow" | "failed"; ms: number | null; error: string | null };
  const checkRows = (Array.isArray(checks) ? checks : []) as Check[];
  const badChecks = checkRows.filter((c) => c.result !== "ok").length;

  const origin = await staffMemberOrigin(supabase, studio?.slug ?? "");
  const host = origin.replace(/^https?:\/\//, "");
  const slug = studio?.slug ?? "";
  const memberDomain = host.startsWith(`${slug}.`) ? host.slice(slug.length + 1) : host;
  const hhmm = (t: string | null | undefined) => (t ? t.slice(0, 5) : null);

  return (
    <AppShell {...shell} title="Studio">
      <SettingsBack />

      <SettingsSection id="identity" title="Studio details">
        <StudioIdentityPanel
          name={studio?.name ?? ""} slug={slug} timezone={studio?.timezone ?? ""}
          currency={studio?.currency ?? ""} country={studio?.country ?? null}
          canEditName={isManagerUp(ctx.role)} memberDomain={memberDomain} />
      </SettingsSection>

      <SettingsSection id="team" title="Team">
        <SettingsSummaryRow title="Team access"
          state="Who can sign in to run the studio — invite managers and front desk, change roles, remove access."
          href="/settings/team" cta="Manage team" />
      </SettingsSection>

      <SettingsSection id="opening-hours" title="Opening hours">
        <OpeningHoursPanel open={hhmm(settings?.open_time)} close={hhmm(settings?.close_time)} />
      </SettingsSection>

      <SettingsSection id="opening-date" title="Opening date">
        <OpeningDatePanel openedOn={settings?.opened_on ?? null} />
      </SettingsSection>

      <SettingsSection id="location" title="Location & self check-in">
        <LocationPanel loc={loc ?? null} />
      </SettingsSection>

      <SettingsSection id="messages" title="Member messages">
        <MessagesSettingPanel enabled={settings?.messages_enabled ?? false} />
        <WebsiteChatPanel
          enabled={settings?.website_chat_enabled ?? false}
          messagesEnabled={settings?.messages_enabled ?? false}
          embedCode={configureChat(CHAT_EMBED_HTML, {
            url: process.env.NEXT_PUBLIC_SUPABASE_URL ?? "",
            key: process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY ?? "",
            slug,
            contact: studio?.contact_email ?? "",
          })} />
      </SettingsSection>

      <SettingsSection id="schedule-checks" title="Website schedule checks">
        <div className="max-w-2xl rounded border border-line bg-surface px-3.5 py-3">
          <p className="text-[12px] leading-[18px] text-ink-2">
            Every 15 minutes we load your website&rsquo;s class schedule the way a visitor does. You
            get an email only when three checks in a row fail or take over 2 seconds (about 45
            minutes down), and one when it is back. A single slow check is listed here and never
            emailed.
          </p>
          {checkRows.length === 0 ? (
            <p className="mt-2 text-[13px] text-ink-2">No checks in the last 7 days yet.</p>
          ) : (
            <>
              <p className="mt-2 text-[13px] text-ink">
                Last 7 days: <span className="num">{checkRows.length}</span> checks,{" "}
                <span className="num">{badChecks}</span> slow or failed.
              </p>
              <div className="mt-2 max-h-72 overflow-auto rounded border border-line">
                <table className="w-full text-left text-[12px] leading-[18px]">
                  <thead className="sticky top-0 bg-paper text-ink-2">
                    <tr><th className="px-2 py-1 font-medium">Time</th><th className="px-2 py-1 font-medium">Result</th>
                      <th className="px-2 py-1 text-right font-medium">Duration</th></tr>
                  </thead>
                  <tbody>
                    {checkRows.map((c) => (
                      <tr key={c.at} className="border-t border-line">
                        <td className="px-2 py-1 text-ink">{c.when}</td>
                        <td className={`px-2 py-1 ${c.result === "ok" ? "text-ink-2" : "font-medium text-ink"}`}>
                          {c.result === "ok" ? "OK" : c.result === "slow" ? "Slow" : `Failed${c.error ? `: ${c.error}` : ""}`}
                        </td>
                        <td className="num px-2 py-1 text-right text-ink-2">
                          {c.ms != null ? `${(c.ms / 1000).toFixed(1)} s` : "–"}
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            </>
          )}
        </div>
      </SettingsSection>

      <SettingsSection id="invoice" title="Invoice details">
        <InvoiceDetailsPanel d={{
          invoice_registered_name: settings?.invoice_registered_name ?? null,
          invoice_proprietor: settings?.invoice_proprietor ?? null,
          invoice_tin: settings?.invoice_tin ?? null,
          invoice_address: settings?.invoice_address ?? null,
          invoice_email: settings?.invoice_email ?? null,
          invoice_landline: settings?.invoice_landline ?? null,
          invoice_mobile: settings?.invoice_mobile ?? null,
          invoice_atp_no: settings?.invoice_atp_no ?? null,
          invoice_atp_date: settings?.invoice_atp_date ?? null,
          invoice_series: settings?.invoice_series ?? null,
          invoice_vat_rate: settings?.invoice_vat_rate ?? 12,
        }} />
      </SettingsSection>

      <SettingsSection id="checkin-code" title="Check-in code">
        <SettingsSummaryRow title="Printable check-in code"
          state="A QR for the wall — members scan it to check in inside the class window."
          href="/settings/studio/checkin-code/print" cta="Print" />
      </SettingsSection>

      <SettingsSection id="closures" title="Closures">
        <SettingsSummaryRow title="Closures & holidays"
          state={(closures ?? 0) === 0 ? "No upcoming closures." : `${closures} upcoming closure${closures === 1 ? "" : "s"}.`}
          href="/settings/closures" cta="Manage" />
      </SettingsSection>
    </AppShell>
  );
}
