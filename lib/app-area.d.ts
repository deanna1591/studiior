export type Area = "coach" | "member";
export declare const AREA_COOKIE: string;
export declare const AREA_MAX_AGE: number;
export declare function isShellUserAgent(ua: string | null | undefined): boolean;
export declare function areaForPath(path: string): Area | null;
export declare function coldStartTarget(a: { path: string; shell: boolean; area: string | null | undefined; signedIn: boolean }): string | null;
export declare function noMemberTarget(a: { shell: boolean; coach: boolean }): string;
export declare function showAreaSwitch(a: { shell: boolean; member: boolean; coach: boolean }): boolean;
export declare function areaFromQuery(value: string | null | undefined): Area | null;
