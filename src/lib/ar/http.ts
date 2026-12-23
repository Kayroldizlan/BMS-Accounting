import { NextResponse } from "next/server";

export function companyIdFrom(request: Request): string | null {
  return new URL(request.url).searchParams.get("companyId");
}

export function invalid(message: string) {
  return NextResponse.json({ error: message }, { status: 400 });
}
