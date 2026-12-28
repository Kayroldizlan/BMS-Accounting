import { Field, SelectField } from "@/components/workspace/field";
import { MYINVOIS_STATES, PROFILE_FIELDS, type ProfileField } from "@/lib/myinvois/readiness";

const LABELS: Record<ProfileField, string> = {
  tin: "TIN",
  registration_no: "Nombor pendaftaran / pengenalan",
  sst_no: "Nombor SST",
  phone: "Telefon",
  email: "E-mel",
  address: "Alamat",
  city: "Bandar",
  state: "Negeri",
  postcode: "Poskod",
  msic: "Kod MSIC (5 digit)",
  activity: "Aktiviti perniagaan",
  classification: "Kod klasifikasi lalai (3 digit)",
};

export function ProfileFields({
  fields,
  values,
}: {
  fields: readonly ProfileField[];
  values: Partial<Record<ProfileField, string | null>>;
}) {
  return (
    <div className="grid gap-3 md:grid-cols-2">
      {fields.map((field) => {
        const current = values[field] ?? "";
        if (field === "state") {
          const options =
            current && !MYINVOIS_STATES.some((state) => state.value === current)
              ? [...MYINVOIS_STATES, { value: current, label: `${current} (kod tidak sah)` }]
              : MYINVOIS_STATES;
          return <SelectField key={field} label={LABELS[field]} name={field} options={options} defaultValue={current} />;
        }
        return (
          <Field
            key={field}
            label={LABELS[field]}
            name={field}
            type={field === "email" ? "email" : "text"}
            defaultValue={current}
            maxLength={Math.max(PROFILE_FIELDS[field], current.length)}
          />
        );
      })}
    </div>
  );
}
