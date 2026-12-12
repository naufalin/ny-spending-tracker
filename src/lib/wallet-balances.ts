import type { SupabaseClient } from "@supabase/supabase-js";
import type { Transaction, Transfer } from "@/types/database";

const BALANCE_PAGE_SIZE = 1_000;

export type WalletBalanceRow = {
  channel_id: string;
  balance: number;
  latest_date: string | null;
  latest_amount: number | null;
  latest_kind: "income" | "expense" | "transfer_in" | "transfer_out" | null;
};

export async function tryWalletBalances(supabase: SupabaseClient, householdId: string) {
  const { data, error } = await supabase
    .rpc("wallet_balances", { p_household_id: householdId });

  if (error) {
    return null;
  }

  return (data || []) as WalletBalanceRow[];
}

export async function loadBalanceTransactions(supabase: SupabaseClient, householdId: string) {
  const rows: Pick<Transaction, "channel_id" | "type" | "amount" | "spent_at">[] = [];

  for (let from = 0; ; from += BALANCE_PAGE_SIZE) {
    const { data, error } = await supabase
      .from("transactions")
      .select("channel_id, type, amount, spent_at")
      .eq("household_id", householdId)
      .order("id")
      .range(from, from + BALANCE_PAGE_SIZE - 1);

    if (error) {
      throw error;
    }

    const page = (data || []) as Pick<
      Transaction,
      "channel_id" | "type" | "amount" | "spent_at"
    >[];
    rows.push(...page);

    if (page.length < BALANCE_PAGE_SIZE) {
      return rows;
    }
  }
}

export async function loadWalletTransfers(supabase: SupabaseClient, householdId: string) {
  const rows: Transfer[] = [];

  for (let from = 0; ; from += BALANCE_PAGE_SIZE) {
    const { data, error } = await supabase
      .from("transfers")
      .select(
        "*, from_channel:channels!transfers_from_channel_id_fkey(id, name), to_channel:channels!transfers_to_channel_id_fkey(id, name)"
      )
      .eq("household_id", householdId)
      .order("transferred_at", { ascending: false })
      .order("created_at", { ascending: false })
      .order("id")
      .range(from, from + BALANCE_PAGE_SIZE - 1);

    if (error) {
      throw error;
    }

    const page = (data || []) as Transfer[];
    rows.push(...page);

    if (page.length < BALANCE_PAGE_SIZE) {
      return rows;
    }
  }
}
