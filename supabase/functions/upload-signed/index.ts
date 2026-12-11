// 고객 자필 서명본 업로드: 사진 여러 장 → PDF 한 개로 묶음
// multipart/form-data: contract_id, document_id?, device?, files[] (앱에서 압축한 jpg 또는 pdf, 장당 500KB, 최대 5장)
import { PDFDocument } from "npm:pdf-lib@1.17.1";
import { adminClient, HttpError, json, requireUser, serve, sha256Hex, userClient } from "../_shared/common.ts";

const MAX_FILES = 5;
const MAX_BYTES = 500 * 1024;

serve(async (req) => {
  const { user } = await requireUser(req);
  const form = await req.formData();
  const contractId = String(form.get("contract_id") ?? "");
  const documentId = form.get("document_id") ? String(form.get("document_id")) : null;
  const device = form.get("device") ? String(form.get("device")) : null;
  const files = form.getAll("files").filter((f): f is File => f instanceof File);
  if (!contractId || files.length === 0) throw new HttpError(400, "BAD_REQUEST");
  if (files.length > MAX_FILES) throw new HttpError(400, "TOO_MANY_FILES");
  for (const f of files) {
    if (f.size > MAX_BYTES) throw new HttpError(400, "FILE_TOO_LARGE");
    if (!["image/jpeg", "application/pdf"].includes(f.type)) throw new HttpError(400, "BAD_MIME");
  }

  const uc = userClient(req);
  const { data: c } = await uc.from("contracts").select("id, user_id, status").eq("id", contractId).maybeSingle();
  if (!c || c.user_id !== user.id) throw new HttpError(404, "NOT_FOUND");
  if (!["sent", "signed_uploaded"].includes(c.status)) throw new HttpError(400, "CONTRACT_NOT_AWAITING_SIGNATURE");

  // 한 개의 PDF로 묶기
  let out: Uint8Array;
  let pages = 0;
  if (files.length === 1 && files[0].type === "application/pdf") {
    out = new Uint8Array(await files[0].arrayBuffer());
    pages = (await PDFDocument.load(out)).getPageCount();
  } else {
    const pdf = await PDFDocument.create();
    for (const f of files) {
      const bytes = new Uint8Array(await f.arrayBuffer());
      if (f.type === "application/pdf") {
        const src = await PDFDocument.load(bytes);
        for (const p of await pdf.copyPages(src, src.getPageIndices())) pdf.addPage(p);
      } else {
        const img = await pdf.embedJpg(bytes);
        // A4 폭(595pt)에 맞춤
        const scale = Math.min(595 / img.width, 842 / img.height);
        const page = pdf.addPage([img.width * scale, img.height * scale]);
        page.drawImage(img, { x: 0, y: 0, width: img.width * scale, height: img.height * scale });
      }
    }
    out = await pdf.save();
    pages = pdf.getPageCount();
  }

  const hash = await sha256Hex(out);
  const path = `${contractId}/signed/${user.id}/${crypto.randomUUID()}.pdf`;
  const admin = adminClient();
  const { error: upErr } = await admin.storage.from("contract-docs")
    .upload(path, out, { contentType: "application/pdf", upsert: false });
  if (upErr) throw upErr;

  const { data: uploadId, error } = await uc.rpc("signed_upload_register", {
    p_contract_id: contractId, p_document_id: documentId, p_file_paths: [path], p_page_count: pages,
    p_mime: "application/pdf", p_size: out.byteLength, p_sha256: hash,
    p_device: device ?? req.headers.get("user-agent"),
  });
  if (error) {
    await admin.storage.from("contract-docs").remove([path]);
    throw new Error(error.message);
  }
  return json({ upload_id: uploadId, sha256: hash, pages });
});
