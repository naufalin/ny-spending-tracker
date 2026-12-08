"use client";

import { useRef, useState, type FormEvent } from "react";
import { Card, Field, buttonClassName, inputClassName, secondaryButtonClassName } from "@/components/app-shell";
import { laundryToday, returnedQuantity, type LaundryBatch, type LaundryItem, type LaundryOwner } from "@/lib/laundry";

export type LaundryBatchInput = {
  sentOn: string;
  items: Array<{ id?: string; name: string; owner_key: string | null; quantity: number }>;
};

export function LaundryBatchForm({ batch, owners, suggestions, onSave, onCancel }: {
  batch?: LaundryBatch;
  owners: LaundryOwner[];
  suggestions: string[];
  onSave: (input: LaundryBatchInput) => Promise<void>;
  onCancel?: () => void;
}) {
  const [rows, setRows] = useState<Array<{ key: number; item?: LaundryItem }>>(() =>
    batch ? batch.items.map((item, key) => ({ key, item })) : [{ key: 0 }]
  );
  const nextRow = useRef(rows.length);
  const pending = useRef(false);
  const [saving, setSaving] = useState(false);
  const [saveError, setSaveError] = useState("");
  const today = laundryToday();
  const latestDropOff = batch?.items.flatMap((item) => Object.keys(item.returns)).sort()[0] ?? today;

  async function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (pending.current) return;
    const fields = new FormData(event.currentTarget);
    const items = rows.map(({ key, item }) => ({
      id: item?.id,
      name: String(fields.get(`name-${key}`) ?? "").trim(),
      owner_key: String(fields.get(`owner-${key}`) ?? "") || null,
      quantity: Number(fields.get(`quantity-${key}`)),
    }));
    if (items.some(({ name }) => !name)) {
      setSaveError("Enter an item name for each row.");
      return;
    }

    pending.current = true;
    setSaving(true);
    setSaveError("");
    try {
      await onSave({ sentOn: String(fields.get("sent_on")), items });
    } catch (reason) {
      setSaveError(reason instanceof Error ? reason.message : "Could not save the batch.");
      pending.current = false;
      setSaving(false);
    }
  }

  return (
    <form onSubmit={save}>
      <fieldset className="min-w-0 space-y-3" disabled={saving}>
        <Field label="Drop-off date">
          <input name="sent_on" type="date" required max={latestDropOff} defaultValue={batch?.sent_on ?? today} className={inputClassName} />
        </Field>
        <h2 className="pt-2 font-black">Items sent</h2>
        <datalist id="laundry-item-suggestions">
          {[...suggestions.values()].map((name) => <option key={name} value={name} />)}
        </datalist>
        {rows.map(({ key: row, item }, index) => (
          <Card key={row} className="space-y-3">
            <Field label="Item name">
              <input name={`name-${row}`} className={inputClassName} placeholder="e.g. Blue striped work shirt" list="laundry-item-suggestions" required maxLength={120} defaultValue={item?.name} />
            </Field>
            <div className="grid grid-cols-[minmax(0,2fr)_minmax(0,1fr)] gap-2">
              <Field label="Owner (optional)">
                <select name={`owner-${row}`} defaultValue={item?.owner_key ?? ""} className={inputClassName}>
                  <option value="">No owner</option>
                  {item?.owner_key && !owners.some((owner) => owner.key === item.owner_key) ? (
                    <option value={item.owner_key}>{item.owner_label}</option>
                  ) : null}
                  {owners.map((owner) => <option key={owner.key} value={owner.key}>{owner.label}</option>)}
                </select>
              </Field>
              <Field label="Quantity">
                <input name={`quantity-${row}`} className={inputClassName} type="number" inputMode="numeric" required min={Math.max(1, item ? returnedQuantity(item) : 0)} max={999} defaultValue={item?.quantity ?? 1} />
              </Field>
            </div>
            {item && returnedQuantity(item) > 0 ? (
              <p className="text-sm text-muted">{returnedQuantity(item)} already returned. This item stays on the checklist.</p>
            ) : null}
            {rows.length > 1 && (!item || returnedQuantity(item) === 0) ? (
              <button type="button" aria-label={`Remove item ${index + 1}`} onClick={() => setRows((values) => values.filter(({ key }) => key !== row))} className="min-h-11 rounded-lg px-2 text-sm font-black text-danger hover:bg-danger-soft">
                Remove
              </button>
            ) : null}
          </Card>
        ))}
        {rows.length < 100 ? (
          <button type="button" onClick={() => {
            const row = nextRow.current++;
            setRows((values) => [...values, { key: row }]);
            requestAnimationFrame(() => document.querySelector<HTMLInputElement>(`[name="name-${row}"]`)?.focus());
          }} className={`${secondaryButtonClassName} w-full`}>+ Add item</button>
        ) : null}
        {saveError ? <p role="alert" className="text-sm font-bold text-danger">{saveError}</p> : null}
        <button className={`${buttonClassName} w-full`}>{saving ? "Saving…" : batch ? "Save changes" : "Save batch"}</button>
        {onCancel ? (
          <button type="button" onClick={onCancel} className={`${secondaryButtonClassName} w-full`}>Cancel</button>
        ) : null}
      </fieldset>
    </form>
  );
}
