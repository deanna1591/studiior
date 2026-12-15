export type FeeMode = "due" | "studio" | "waive";
export function freeFeeState(
  kind: string | undefined, terms: { required: boolean; credit_covers?: boolean } | null | undefined,
): { creditCovers: boolean; feeChoice: boolean };
export function creditLine(feeText: string): string;
export function feeFields(o: {
  feeChoice: boolean; isInstructor: boolean; feeMode: FeeMode; feeNote?: string;
}): { fee_choice?: FeeMode; fee_note?: string };
