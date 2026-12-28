export const MYINVOIS_CANCEL_WINDOW_HOURS = 72;

export function cancellationWindowOpen(validatedAt: Date, now = new Date()): boolean {
  const elapsedMs = now.getTime() - validatedAt.getTime();
  return elapsedMs >= 0 && elapsedMs <= MYINVOIS_CANCEL_WINDOW_HOURS * 60 * 60 * 1000;
}

export function credentialConfigured(clientId: string | undefined, clientSecret: string | undefined): boolean {
  return Boolean(clientId?.trim() && clientSecret?.trim());
}

export type ReadinessItem = {
  key: string;
  ready: boolean;
  detail: string;
};

export function companyProfileGaps(input: {
  tin: string | null | undefined;
  registrationNo: string | null | undefined;
  msic: string | null | undefined;
  phone: string | null | undefined;
  activity?: string | null;
  address?: string | null;
  city?: string | null;
  classification?: string | null;
}): string[] {
  const gaps: string[] = [];
  if (!input.tin?.trim()) gaps.push("TIN syarikat");
  if (!input.registrationNo?.trim()) gaps.push("Nombor pendaftaran syarikat");
  if (!input.msic?.trim()) gaps.push("Kod MSIC");
  if (!input.phone?.trim()) gaps.push("Telefon pembekal");
  if ("activity" in input && !input.activity?.trim()) gaps.push("Aktiviti perniagaan");
  if ("address" in input && !input.address?.trim()) gaps.push("Alamat syarikat");
  if ("city" in input && !input.city?.trim()) gaps.push("Bandar syarikat");
  if ("classification" in input && !input.classification?.trim()) gaps.push("Kod klasifikasi lalai");
  return gaps;
}

export function buyerProfileIncomplete(input: {
  tin: string | null | undefined;
  registration_no: string | null | undefined;
  phone: string | null | undefined;
}): boolean {
  return !input.tin?.trim() || !input.registration_no?.trim() || !input.phone?.trim();
}

export const MYINVOIS_STATES = [
  { value: "01", label: "01 · Johor" },
  { value: "02", label: "02 · Kedah" },
  { value: "03", label: "03 · Kelantan" },
  { value: "04", label: "04 · Melaka" },
  { value: "05", label: "05 · Negeri Sembilan" },
  { value: "06", label: "06 · Pahang" },
  { value: "07", label: "07 · Pulau Pinang" },
  { value: "08", label: "08 · Perak" },
  { value: "09", label: "09 · Perlis" },
  { value: "10", label: "10 · Selangor" },
  { value: "11", label: "11 · Terengganu" },
  { value: "12", label: "12 · Sabah" },
  { value: "13", label: "13 · Sarawak" },
  { value: "14", label: "14 · Wilayah Persekutuan Kuala Lumpur" },
  { value: "15", label: "15 · Wilayah Persekutuan Labuan" },
  { value: "16", label: "16 · Wilayah Persekutuan Putrajaya" },
  { value: "17", label: "17 · Tidak berkenaan" },
];

export const PROFILE_FIELDS = {
  tin: 20,
  registration_no: 40,
  sst_no: 40,
  phone: 30,
  email: 200,
  address: 150,
  city: 50,
  state: 2,
  postcode: 10,
  msic: 5,
  activity: 300,
  classification: 3,
} as const;

export type ProfileField = keyof typeof PROFILE_FIELDS;

export function readProfile(source: { get(name: string): unknown }, fields: readonly ProfileField[]) {
  const profile: Partial<Record<ProfileField, string>> = {};
  for (const field of fields) {
    const value = String(source.get(field) ?? "").trim();
    if (value.length > PROFILE_FIELDS[field]) throw new Error(`${field} terlalu panjang.`);
    profile[field] = value;
  }
  if (profile.msic && !/^\d{5}$/.test(profile.msic)) throw new Error("Kod MSIC mesti lima digit.");
  if (profile.classification && !/^\d{3}$/.test(profile.classification)) throw new Error("Kod klasifikasi mesti tiga digit.");
  if (profile.state && !MYINVOIS_STATES.some((state) => state.value === profile.state)) throw new Error("Kod negeri tidak sah.");
  return profile;
}

export const CUSTOMER_PROFILE_FIELDS: ProfileField[] = ["tin", "registration_no", "sst_no", "phone", "email", "address", "city", "state", "postcode"];
export const COMPANY_PROFILE_FIELDS: ProfileField[] = [...CUSTOMER_PROFILE_FIELDS, "msic", "activity", "classification"];

/** MyInvois expects a percentage; stored tax rates are fractions. */
export function taxPercent(rate: string | number | null | undefined): string {
  const percent = Number(rate ?? 0) * 100;
  return Number.isFinite(percent) ? String(Number(percent.toFixed(4))) : "0";
}

export function derivedTaxPercent(net: string | number, tax: string | number): string {
  const base = Number(net);
  return base > 0 ? taxPercent(Number(tax) / base) : "0";
}
