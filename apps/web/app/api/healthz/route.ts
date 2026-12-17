// Kubernetes probe for the web pod: process-only, never calls the API (so an API outage
// does not cascade into web restarts). Not a load-test target.
import { NextResponse } from 'next/server';

export const dynamic = 'force-dynamic';

export function GET() {
  return NextResponse.json({ ok: true });
}
