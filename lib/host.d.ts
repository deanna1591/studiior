export function resolveHost(host: string): { app: "staff" | "member"; slug?: string };
export function requestHost(headers: { get(name: string): string | null }): string;
