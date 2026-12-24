import { DEMO_TABLES, demoRpc, isDemoReadRpc } from "@/lib/demo/data";

type Row = Record<string, unknown>;

class DemoQuery implements PromiseLike<{ data: Row[] | Row | null; error: null; count: number | null }> {
  private filters: Array<(row: Row) => boolean> = [];
  private orderBy: { column: string; ascending: boolean } | null = null;
  private rowLimit: number | null = null;
  private countExact = false;
  private head = false;
  private singleMode: "many" | "single" | "maybe" = "many";

  constructor(private readonly table: string) {}

  select(_columns?: string, options?: { count?: string; head?: boolean }) {
    this.countExact = options?.count === "exact";
    this.head = Boolean(options?.head);
    return this;
  }

  eq(column: string, value: unknown) {
    this.filters.push((row) => row[column] === value);
    return this;
  }

  in(column: string, values: unknown[]) {
    this.filters.push((row) => values.includes(row[column]));
    return this;
  }

  order(column: string, options?: { ascending?: boolean }) {
    this.orderBy = { column, ascending: options?.ascending ?? true };
    return this;
  }

  limit(count: number) {
    this.rowLimit = count;
    return this;
  }

  maybeSingle() {
    this.singleMode = "maybe";
    return this;
  }

  single() {
    this.singleMode = "single";
    return this;
  }

  private rows(): Row[] {
    let rows = [...(DEMO_TABLES[this.table] ?? [])];
    for (const filter of this.filters) rows = rows.filter(filter);
    if (this.orderBy) {
      const { column, ascending } = this.orderBy;
      rows.sort((left, right) => {
        const a = String(left[column] ?? "");
        const b = String(right[column] ?? "");
        return ascending ? a.localeCompare(b) : b.localeCompare(a);
      });
    }
    if (this.rowLimit !== null) rows = rows.slice(0, this.rowLimit);
    return rows;
  }

  then<TResult1 = { data: Row[] | Row | null; error: null; count: number | null }, TResult2 = never>(
    onfulfilled?: ((value: { data: Row[] | Row | null; error: null; count: number | null }) => TResult1 | PromiseLike<TResult1>) | null,
    onrejected?: ((reason: unknown) => TResult2 | PromiseLike<TResult2>) | null,
  ) {
    const rows = this.rows();
    const payload = this.singleMode === "many"
      ? { data: this.head ? null : rows, error: null, count: this.countExact ? rows.length : null }
      : { data: rows[0] ?? null, error: null, count: this.countExact ? rows.length : null };
    return Promise.resolve(payload).then(onfulfilled, onrejected);
  }
}

export function createDemoClient() {
  return {
    from(table: string) {
      return new DemoQuery(table);
    },
    async rpc(name: string, _args?: Record<string, unknown>) {
      if (!isDemoReadRpc(name)) {
        return { data: null, error: { message: "Demo mode is read-only." } };
      }
      return { data: demoRpc(name), error: null };
    },
  };
}
