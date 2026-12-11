// 판매자 보관함 서류를 계약 서류로 복사하고 고객에게 전달
// POST { contract_id, seller_doc_id, purpose: 'sign' | 'view' }  (판매자 JWT)
import { adminClient, HttpError, json, serve, sha256Hex, userClient } from "../_shared/common.ts";

serve(async (req) => {
  const { contract_id, seller_doc_id, purpose = "sign" } = await req.json();
  if (!contract_id || !seller_doc_id || !["sign", "view"].includes(purpose)) throw new HttpError(400, "BAD_REQUEST");

  const uc = userClient(req);
  // RLS로 본인 보관함 서류·본인 계약인지 확인
  const { data: doc } = await uc.from("seller_document_storage")
    .select("id, name, file_path, mime, doc_type_id").eq("id", seller_doc_id).maybeSingle();
  if (!doc?.file_path) throw new HttpError(404, "SOURCE_NOT_FOUND");
  const { data: contract } = await uc.from("contracts").select("id, seller_id, status").eq("id", contract_id).maybeSingle();
  if (!contract) throw new HttpError(404, "NOT_FOUND");
  const { data: me } = await uc.auth.getUser();
  if (contract.seller_id !== me.user?.id) throw new HttpError(403, "FORBIDDEN");

  const admin = adminClient();
  const { data: blob, error: dlErr } = await admin.storage.from("seller-vault").download(doc.file_path);
  if (dlErr || !blob) throw new HttpError(404, "SOURCE_FILE_MISSING");
  const bytes = new Uint8Array(await blob.arrayBuffer());
  const hash = await sha256Hex(bytes);
  const ext = doc.file_path.split(".").pop() ?? "pdf";
  const dest = `${contract_id}/original/${crypto.randomUUID()}.${ext}`;
  const { error: upErr } = await admin.storage.from("contract-docs")
    .upload(dest, bytes, { contentType: doc.mime ?? "application/pdf", upsert: false });
  if (upErr) throw upErr;

  // 기록·상태 변경·알림은 판매자 권한 RPC에서 (권한 재확인)
  const { data: docId, error } = await uc.rpc("contract_document_register", {
    p_contract_id: contract_id, p_seller_doc_id: seller_doc_id, p_file_path: dest, p_sha256: hash,
    p_size: bytes.byteLength, p_purpose: purpose, p_doc_type_id: doc.doc_type_id, p_name: doc.name,
  });
  if (error) {
    await admin.storage.from("contract-docs").remove([dest]);
    throw new Error(error.message);
  }
  return json({ document_id: docId, sha256: hash });
});
