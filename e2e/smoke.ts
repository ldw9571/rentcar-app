// 실제 Supabase 서버를 대상으로 처음부터 끝까지 흐름을 점검합니다.
// 앱과 똑같이 Publishable key + 각 역할의 로그인 토큰만 씁니다 (service role 키 없음).
//
// 필요한 환경 변수
//   SUPABASE_URL, SUPABASE_KEY(Publishable key)
//   MASTER_CODE : 워크플로가 DB에 미리 만든 "자동 점검" 조직의 마스터 초대코드
//
// 흐름: 마스터 가입 → 판매자 초대·가입 → 고객 2명 가입 → 매물 등록 → 마스터 승인 → 검색·대기열
//      → 순번 넘김 → 계약 생성 → 보관함 서류 → 서류 발송 → 고객 내려받기 → 서명본 업로드
//      → 반려 → 재업로드 → 승인 → 계약 확정(판매 완료) + 권한 차단 확인
import { createClient, type SupabaseClient } from "npm:@supabase/supabase-js@2";
import { PDFDocument, StandardFonts } from "npm:pdf-lib@1.17.1";

const SB_URL = Deno.env.get("SUPABASE_URL")!;
const KEY = Deno.env.get("SUPABASE_KEY")!;
const MASTER_CODE = Deno.env.get("MASTER_CODE")!;
if (!SB_URL || !KEY || !MASTER_CODE) throw new Error("SUPABASE_URL, SUPABASE_KEY, MASTER_CODE 필요");

let passed = 0;
const failures: string[] = [];
function ok(cond: unknown, msg: string) {
  if (cond) {
    passed++;
    console.log(`  ✓ ${msg}`);
  } else {
    failures.push(msg);
    console.log(`  ✗ ${msg}`);
  }
}
function must<T>(res: { data: T; error: unknown }, msg: string): T {
  if (res.error) {
    const e = res.error as { message?: string };
    console.log(`  ✗ ${msg}: ${e.message ?? JSON.stringify(res.error)}`);
    throw new Error(`${msg} 실패`);
  }
  passed++;
  console.log(`  ✓ ${msg}`);
  return res.data;
}
function step(name: string) {
  console.log(`\n■ ${name}`);
}

const client = () =>
  createClient(SB_URL, KEY, { auth: { persistSession: false, autoRefreshToken: false } });

// 실행마다 겹치지 않는 휴대폰 번호 (010-9xxx-xxxx)
const runId = Date.now().toString().slice(-7);
const phone = (n: number) => `0109${String((Number(runId) + n * 1111) % 10000000).padStart(7, "0")}`;
const password = crypto.randomUUID();

async function signUp(name: string, ph: string, inviteCode?: string): Promise<SupabaseClient> {
  const sb = client();
  const { error } = await sb.auth.signUp({
    email: `${ph}@phone.carrent.local`,
    password,
    options: { data: { name, phone: ph, ...(inviteCode ? { invite_code: inviteCode } : {}) } },
  });
  if (error) throw new Error(`${name} 가입 실패: ${error.message}`);
  const { data } = await sb.auth.getSession();
  if (!data.session) throw new Error(`${name} 가입 후 세션 없음 (Confirm email이 켜져 있나요?)`);
  return sb;
}
async function myProfile(sb: SupabaseClient) {
  const { data: u } = await sb.auth.getUser();
  return must(await sb.from("profiles").select("*").eq("user_id", u.user!.id).single(), "내 프로필 조회");
}
async function makePdf(text: string): Promise<Uint8Array<ArrayBuffer>> {
  const pdf = await PDFDocument.create();
  const page = pdf.addPage([595, 842]);
  page.drawText(text, { x: 50, y: 780, size: 14, font: await pdf.embedFont(StandardFonts.Helvetica) });
  return new Uint8Array(await pdf.save());
}
async function callFn(sb: SupabaseClient, name: string, body: BodyInit, json = true) {
  const { data } = await sb.auth.getSession();
  const res = await fetch(`${SB_URL}/functions/v1/${name}`, {
    method: "POST",
    headers: {
      apikey: KEY,
      Authorization: `Bearer ${data.session!.access_token}`,
      ...(json ? { "Content-Type": "application/json" } : {}),
    },
    body,
  });
  const out = await res.json().catch(() => ({}));
  return { status: res.status, body: out as Record<string, unknown> };
}

// ---------------------------------------------------------------
step("0. 서버 응답");
const anon = client();
must(await anon.rpc("ping"), "ping");

step("1. 마스터 가입 (초대코드)");
const master = await signUp("점검마스터", phone(1), MASTER_CODE);
const mp = await myProfile(master);
ok(mp.role === "master", "역할 = master");

step("2. 판매자 초대·가입");
const inv = must(await master.rpc("invite_seller"), "마스터가 판매자 초대코드 발급") as { code: string }[];
const seller = await signUp("점검판매", phone(2), inv[0].code);
const sp = await myProfile(seller);
ok(sp.role === "seller" && sp.org_id === mp.org_id, "역할 = seller, 마스터 조직에 자동 배정");
{
  const again = client();
  const { error } = await again.auth.signUp({
    email: `${phone(9)}@phone.carrent.local`,
    password,
    options: { data: { name: "x", phone: phone(9), invite_code: inv[0].code } },
  });
  ok(error, "쓴 초대코드 재사용 차단");
}

step("3. 고객 2명 가입 (초대 없이)");
const custA = await signUp("홍점검", phone(3));
const custB = await signUp("이점검", phone(4));
ok((await myProfile(custA)).role === "user", "고객 A 역할 = user");

step("4. 판매자 매물 등록 → 마스터 승인");
const cats = must(
  await seller.from("vehicle_categories").select("id, level").eq("level", 3).limit(1),
  "차량 분류 조회",
) as { id: string }[];
const vehicle = must(
  await seller.from("vehicles").insert({
    seller_id: sp.user_id,
    org_id: sp.org_id,
    category_id: cats[0].id,
    title: `[자동 점검] 테스트 차량 ${runId}`,
    monthly_price: 500000,
    deposit: 0,
    term_months: 36,
    status: "pending",
  }).select("id").single(),
  "매물 등록 (승인 대기)",
) as { id: string };
const vid = vehicle.id;
{
  const { data } = await custA.from("vehicles").select("id").eq("id", vid);
  ok((data ?? []).length === 0, "승인 전 매물은 고객에게 안 보임");
  const { error } = await seller.from("vehicles").update({ status: "active" }).eq("id", vid);
  ok(error, "판매자가 직접 승인 불가");
}
must(await master.rpc("vehicle_approve", { p_vehicle_id: vid, p_ok: true }), "마스터 승인");

step("5. 고객 검색·대기열");
{
  const { data } = await custA.from("vehicles").select("id, status").eq("id", vid).single();
  ok(data?.status === "active", "승인된 매물이 고객에게 보임");
}
must(await custA.rpc("search_vehicles", { p_filters: {}, p_sort: "latest" }), "검색 실행");
const qa = (must(await custA.rpc("queue_join", { p_vehicle_id: vid }), "고객 A 대기 등록") as { queue_id: string }[])[0];
{
  const { error } = await custA.rpc("queue_join", { p_vehicle_id: vid });
  ok(error, "같은 차량 중복 대기 차단");
}
const qb = (must(await custB.rpc("queue_join", { p_vehicle_id: vid }), "고객 B 대기 등록") as {
  queue_id: string;
  my_position: number;
}[])[0];
ok(qb.my_position === 2, "고객 B 순번 2");

step("6. 판매자 대기열 처리 → 계약 생성");
{
  const rows = must(await seller.rpc("seller_queue", { p_vehicle_id: vid }), "판매자 대기열 조회") as {
    queue_id: string;
    customer_name: string;
    customer_phone: string;
  }[];
  const first = rows.find((r) => r.queue_id === qa.queue_id);
  ok(first?.customer_name === "홍*검", "이름 마스킹 (홍*검)");
  ok(first?.customer_phone?.includes("****"), "연락처 마스킹");
}
must(await seller.rpc("queue_set_status", { p_queue_id: qa.queue_id, p_status: "skip", p_reason: "자동 점검" }), "1번 순번 넘김");
must(await seller.rpc("queue_set_status", { p_queue_id: qb.queue_id, p_status: "consulting" }), "고객 B 상담 중");
const cid = must(await seller.rpc("contract_create", { p_queue_id: qb.queue_id, p_terms: {} }), "계약 생성") as string;
{
  const { data } = await seller.from("vehicles").select("status").eq("id", vid).single();
  ok(data?.status === "reserved", "차량 예약 상태");
}

step("7. 판매자 보관함 → 서류 발송");
const vaultPath = `${sp.user_id}/${runId}.pdf`;
must(
  await seller.storage.from("seller-vault").upload(vaultPath, await makePdf(`E2E contract ${runId}`), {
    contentType: "application/pdf",
  }),
  "보관함에 PDF 업로드",
);
const sdoc = must(
  await seller.from("seller_document_storage").insert({
    folder: "자동 점검",
    name: `점검 계약서 ${runId}`,
    file_path: vaultPath,
    mime: "application/pdf",
    size_bytes: 1000,
  }).select("id").single(),
  "보관함 서류 등록",
) as { id: string };
const sent = await callFn(seller, "send-documents", JSON.stringify({ contract_id: cid, seller_doc_id: sdoc.id, purpose: "sign" }));
ok(sent.status === 200 && sent.body.document_id, `send-documents 함수 (HTTP ${sent.status} ${sent.body.error ?? ""})`);
const did = sent.body.document_id as string;

step("8. 고객 내려받기 → 서명본 업로드");
{
  const { data } = await custA.from("contracts").select("id").eq("id", cid);
  ok((data ?? []).length === 0, "다른 고객은 남의 계약을 못 봄");
}
const delivery = must(
  await custB.from("document_deliveries").select("id").eq("contract_id", cid),
  "받은 서류 목록",
) as { id: string }[];
ok(delivery.length === 1, "받은 서류 1건");
const doc = must(await custB.from("contract_documents").select("file_path").eq("id", did).single(), "계약 서류 조회") as {
  file_path: string;
};
const dl = await custB.storage.from("contract-docs").download(doc.file_path);
ok(!dl.error && dl.data && dl.data.size > 0, "계약 고객이 PDF 내려받기");
{
  const other = await custA.storage.from("contract-docs").download(doc.file_path);
  ok(other.error, "다른 고객은 파일 내려받기 차단");
}
must(await custB.rpc("delivery_mark_downloaded", { p_delivery_id: delivery[0].id }), "내려받음 표시");

async function uploadSigned(label: string) {
  const fd = new FormData();
  fd.append("contract_id", cid);
  fd.append("document_id", did);
  fd.append("device", "e2e");
  fd.append("files", new File([await makePdf(`signed ${label}`)], "page1.pdf", { type: "application/pdf" }));
  const r = await callFn(custB, "upload-signed", fd, false);
  ok(r.status === 200 && r.body.upload_id, `upload-signed 함수: ${label} (HTTP ${r.status} ${r.body.error ?? ""})`);
  return r.body.upload_id as string;
}
const up1 = await uploadSigned("first");

step("9. 판매자 반려 → 재업로드 → 승인 → 계약 확정");
must(await seller.rpc("signed_upload_review", { p_upload_id: up1, p_accept: false, p_reason: "서명란 누락(점검)" }), "1차 반려");
const up2 = await uploadSigned("second");
{
  const { error } = await seller.rpc("contract_verify", { p_contract_id: cid });
  ok(error, "서명본 승인 전 확정 차단");
}
must(await seller.rpc("signed_upload_review", { p_upload_id: up2, p_accept: true }), "2차 승인");
must(await seller.rpc("contract_verify", { p_contract_id: cid }), "계약 확정");
{
  const { data: c } = await seller.from("contracts").select("status").eq("id", cid).single();
  ok(c?.status === "verified", "계약 상태 verified");
  const { data: v } = await seller.from("vehicles").select("status").eq("id", vid).single();
  ok(v?.status === "sold", "차량 판매 완료");
}

step("10. 권한 차단");
{
  const { data } = await master.from("contract_documents").select("id").eq("contract_id", cid);
  ok((data ?? []).length === 0, "마스터는 계약 서류 내용을 못 봄");
  const { data: logs } = await master.from("audit_logs").select("id").limit(1);
  ok((logs ?? []).length > 0, "마스터는 자기 조직 감사 로그 조회");
  const { data: profs } = await custA.from("profiles").select("user_id");
  ok((profs ?? []).length === 1, "고객은 본인 프로필만");
  const { error } = await anon.from("profiles").select("user_id").limit(1);
  const { data: anonRows } = await anon.from("profiles").select("user_id").limit(1);
  ok(error || (anonRows ?? []).length === 0, "로그인 안 한 사람은 프로필 못 봄");
}

console.log(`\n결과: 통과 ${passed}개, 실패 ${failures.length}개`);
if (failures.length) {
  for (const f of failures) console.log(`  - ${f}`);
  Deno.exit(1);
}
