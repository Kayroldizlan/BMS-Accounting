import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";

export function Field({
  label,
  name,
  id = name,
  type = "text",
  defaultValue,
  required,
  step,
  maxLength,
}: {
  label: string;
  name: string;
  id?: string;
  type?: string;
  defaultValue?: string;
  required?: boolean;
  step?: string;
  maxLength?: number;
}) {
  return (
    <div className="grid gap-1.5">
      <Label htmlFor={id}>{label}</Label>
      <Input id={id} name={name} type={type} defaultValue={defaultValue} required={required} step={step} maxLength={maxLength} />
    </div>
  );
}

export function SelectField({
  label,
  name,
  id = name,
  options,
  defaultValue,
  required,
}: {
  label: string;
  name: string;
  id?: string;
  options: Array<{ value: string; label: string }>;
  defaultValue?: string;
  required?: boolean;
}) {
  return (
    <div className="grid gap-1.5">
      <Label htmlFor={id}>{label}</Label>
      <select
        id={id}
        name={name}
        defaultValue={defaultValue}
        required={required}
        className="h-8 rounded-lg border bg-background px-2 text-sm"
      >
        <option value="">—</option>
        {options.map((option) => (
          <option key={option.value} value={option.value}>
            {option.label}
          </option>
        ))}
      </select>
    </div>
  );
}
