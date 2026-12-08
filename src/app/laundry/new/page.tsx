"use client";

import { useRef } from "react";
import { useRouter } from "next/navigation";
import { PageHeader, ProtectedPage } from "@/components/app-shell";
import { LaundryBack, LaundryLoading, LaundryLoadError, useLaundryData } from "@/components/laundry";
import { LaundryBatchForm, type LaundryBatchInput } from "@/components/laundry-batch-form";
import { getSupabaseClient } from "@/lib/supabase/client";

function NewLaundryContent({ householdId, userId }: { householdId: string; userId: string }) {
  const router = useRouter();
  const { batches, owners, error, reload } = useLaundryData(householdId, undefined, userId);
  const batchId = useRef<string | null>(null);
  const suggestions = new Map<string, string>();
  for (const batch of batches ?? []) {
    for (const item of batch.items) {
      const key = item.name.toLowerCase();
      if (!suggestions.has(key)) suggestions.set(key, item.name);
    }
  }

  async function save({ sentOn, items }: LaundryBatchInput) {
    batchId.current ??= crypto.randomUUID();
    const { error } = await getSupabaseClient().rpc("create_laundry_batch", {
      p_batch_id: batchId.current,
      p_household_id: householdId,
      p_sent_on: sentOn,
      p_items: items,
    });
    if (error) throw new Error(error.message);
    router.push("/laundry");
  }

  return (
    <div className="max-w-xl">
      <LaundryBack />
      <PageHeader title="New batch" />
      {error ? <LaundryLoadError error={error} reload={reload} /> : !batches ? <LaundryLoading /> : (
        <LaundryBatchForm owners={owners} suggestions={[...suggestions.values()]} onSave={save} />
      )}
    </div>
  );
}

export default function NewLaundryPage() {
  return <ProtectedPage>{({ context }) => (
    <NewLaundryContent key={context.householdId} householdId={context.householdId} userId={context.user.id} />
  )}</ProtectedPage>;
}
