// NoteDrop frontend (Google Cloud Storage uzerinde statik site olarak calisir).
// Giris: Microsoft Entra ID (MSAL.js). API: AWS API Gateway (JWT ile korunur).
"use strict";

const cfg = window.NOTEDROP_CONFIG || {};
const $ = (id) => document.getElementById(id);

// ---------------------------------------------------------------------------
// 1) Google Analytics 4 (yalnizca measurement ID verilmisse yuklenir)
// ---------------------------------------------------------------------------
window.dataLayer = window.dataLayer || [];
function gtag() { window.dataLayer.push(arguments); }
// "G-" ile baslamiyorsa (ornek: henuz "none") GA yuklenmez.
const gaEnabled = /^G-/.test(cfg.gaMeasurementId || "");
if (gaEnabled) {
  const s = document.createElement("script");
  s.async = true;
  s.src = "https://www.googletagmanager.com/gtag/js?id=" + encodeURIComponent(cfg.gaMeasurementId);
  document.head.appendChild(s);
  gtag("js", new Date());
  gtag("config", cfg.gaMeasurementId);
}
// Ozel olay (custom event) gondermek icin kucuk yardimci.
function track(eventName, params) {
  if (gaEnabled) gtag("event", eventName, params || {});
}

// ---------------------------------------------------------------------------
// 2) Kimlik dogrulama - Microsoft Entra ID (MSAL)
//
// NASIL CALISIYOR?
//  - Kullanici "Sign in" deyince Microsoft'un giris penceresi (popup) acilir.
//  - Giris basarili olunca Entra ID bize imzali bir ID token (JWT) verir.
//  - Bu token'i her API isteginde "Authorization: Bearer <token>" basliginda yollariz.
//  - AWS API Gateway'deki JWT authorizer token'in:
//      * imzasini (Microsoft'un acik anahtarlariyla),
//      * issuer'ini  (https://login.microsoftonline.com/<tenant>/v2.0),
//      * audience'ini (bizim uygulamanin client id'si),
//      * suresini (exp)
//    kontrol eder. Biri tutmazsa istek Lambda'ya hic ulasmaz, 401 doner.
//
// NEDEN ID TOKEN? Ogrenci tenant'larinda ozel API scope'una (api://...) admin
// onayi gerekebiliyor. ID token'in audience'i zaten bizim client id oldugu icin
// ek izin istemeden backend'de dogrulanabiliyor. Gercek bir urunde ayri bir
// "API scope" acip access token kullanmak daha dogru olur (README'de yaziyor).
// ---------------------------------------------------------------------------
const LOGIN_SCOPES = ["openid", "profile"];

const msalInstance = new msal.PublicClientApplication({
  auth: {
    clientId: cfg.clientId,
    // Sadece kendi tenant'imizdaki kullanicilar girebilsin (single tenant).
    authority: "https://login.microsoftonline.com/" + cfg.tenantId,
    // Bu adres Entra'daki uygulama kaydinda "SPA redirect URI" olarak kayitli olmali.
    // Site https://storage.googleapis.com/<bucket>/index.html adresinde oldugu icin
    // sadece origin degil, sayfanin tam yolu kullaniliyor.
    redirectUri: window.location.origin + window.location.pathname,
  },
  // Token'lar sekme kapaninca silinsin diye sessionStorage.
  cache: { cacheLocation: "sessionStorage" },
});

let account = null;

async function initAuth() {
  await msalInstance.initialize();          // MSAL v3'te zorunlu ilk adim
  await msalInstance.handleRedirectPromise(); // popup/redirect donusunu isler
  const accounts = msalInstance.getAllAccounts();
  if (accounts.length > 0) {
    account = accounts[0];
    msalInstance.setActiveAccount(account);
  }
  renderAuth();
  if (account) loadNotes();
}

async function login() {
  try {
    const result = await msalInstance.loginPopup({ scopes: LOGIN_SCOPES });
    account = result.account;
    msalInstance.setActiveAccount(account);
    track("login", { method: "entra_id" });
    renderAuth();
    loadNotes();
  } catch (err) {
    console.error(err);
    alert("Sign-in failed: " + err.message);
  }
}

function logout() {
  msalInstance.logoutPopup({ account });
  account = null;
  renderAuth();
}

// Her API cagrisindan once gecerli bir ID token al.
// acquireTokenSilent: token onbellekte gecerliyse onu, suresi dolduysa
// kullaniciya bir sey sormadan yenisini getirir.
async function getIdToken() {
  try {
    const result = await msalInstance.acquireTokenSilent({ scopes: LOGIN_SCOPES, account });
    return result.idToken;
  } catch (err) {
    // Sessiz yenileme olmazsa (ornegin oturum kapandiysa) tekrar giris iste.
    const result = await msalInstance.acquireTokenPopup({ scopes: LOGIN_SCOPES, account });
    return result.idToken;
  }
}

// Token'i Authorization basligina ekleyerek API'yi cagir.
async function api(method, path, body) {
  const token = await getIdToken();
  const res = await fetch(cfg.apiUrl.replace(/\/$/, "") + path, {
    method,
    headers: {
      "Authorization": "Bearer " + token,
      "Content-Type": "application/json",
    },
    body: body ? JSON.stringify(body) : undefined,
  });
  const data = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error(data.error || data.message || ("HTTP " + res.status));
  return data;
}

// ---------------------------------------------------------------------------
// 3) Uygulama: notlari listele, yukle, indir, sil
// ---------------------------------------------------------------------------
function renderAuth() {
  const signedIn = !!account;
  $("login-btn").hidden = signedIn;
  $("logout-btn").hidden = !signedIn;
  $("app").hidden = !signedIn;
  $("welcome").hidden = signedIn;
  $("user-name").textContent = signedIn ? (account.name || account.username) : "";
}

function formatSize(bytes) {
  if (!bytes) return "-";
  if (bytes < 1024) return bytes + " B";
  if (bytes < 1024 * 1024) return (bytes / 1024).toFixed(1) + " KB";
  return (bytes / 1024 / 1024).toFixed(1) + " MB";
}

function escapeHtml(text) {
  const div = document.createElement("div");
  div.textContent = text;
  return div.innerHTML;
}

async function loadNotes() {
  const tbody = $("notes-body");
  try {
    const data = await api("GET", "/notes");
    if (data.notes.length === 0) {
      tbody.innerHTML = '<tr><td colspan="5" class="muted">No notes yet.</td></tr>';
      return;
    }
    tbody.innerHTML = data.notes.map((n) => `
      <tr>
        <td>${escapeHtml(n.title)}</td>
        <td>${escapeHtml(n.fileName)}</td>
        <td>${formatSize(n.sizeBytes)}</td>
        <td><span class="badge ${escapeHtml(n.status)}">${escapeHtml(n.status)}</span></td>
        <td>
          <button class="secondary" data-action="download" data-id="${n.noteId}" ${n.status !== "ready" ? "disabled" : ""}>Download</button>
          <button class="secondary" data-action="share" data-id="${n.noteId}" ${n.status !== "ready" ? "disabled" : ""}>Share</button>
          <button class="secondary" data-action="delete" data-id="${n.noteId}">Delete</button>
        </td>
      </tr>`).join("");
  } catch (err) {
    tbody.innerHTML = `<tr><td colspan="5">Error: ${escapeHtml(err.message)}</td></tr>`;
  }
}

async function uploadNote(event) {
  event.preventDefault();
  const file = $("file").files[0];
  const title = $("title").value.trim();
  const status = $("upload-status");
  if (!file || !title) return;

  $("upload-btn").disabled = true;
  try {
    status.textContent = "Creating note...";
    const contentType = file.type || "application/octet-stream";
    const note = await api("POST", "/notes", {
      title, fileName: file.name, contentType, size: file.size,
    });

    // Dosya API'den gecmez: tarayici dosyayi S3'e presigned URL ile dogrudan koyar.
    status.textContent = "Uploading file to private bucket...";
    const put = await fetch(note.uploadUrl, {
      method: "PUT",
      headers: { "Content-Type": note.contentType },
      body: file,
    });
    if (!put.ok) throw new Error("S3 upload failed: HTTP " + put.status);

    // GA4 ozel olayi (odevde istenen custom event)
    track("upload_note", { file_type: contentType, file_size_kb: Math.round(file.size / 1024) });

    status.textContent = "Uploaded. The processor function is checking the file...";
    $("upload-form").reset();
    await loadNotes();
    // Processor Lambda birkac saniyede 'ready' yapar; bir kez daha yenile.
    setTimeout(loadNotes, 4000);
  } catch (err) {
    status.textContent = "Error: " + err.message;
  } finally {
    $("upload-btn").disabled = false;
  }
}

async function onTableClick(event) {
  const btn = event.target.closest("button[data-action]");
  if (!btn) return;
  const id = btn.dataset.id;
  try {
    if (btn.dataset.action === "download") {
      const data = await api("GET", "/notes/" + id + "/download");
      track("download_note", { note_id: id });
      window.location.href = data.downloadUrl;
    } else if (btn.dataset.action === "share") {
      // Backend, Google Secret Manager'daki anahtarla imzali 24 saatlik bir link uretir.
      const data = await api("POST", "/notes/" + id + "/share");
      track("share_note", { note_id: id });
      try { await navigator.clipboard.writeText(data.shareUrl); } catch (e) { /* izin yoksa sadece goster */ }
      prompt("Share link (valid for 24 hours, copied to clipboard):", data.shareUrl);
    } else if (btn.dataset.action === "delete") {
      if (!confirm("Delete this note?")) return;
      await api("DELETE", "/notes/" + id);
      loadNotes();
    }
  } catch (err) {
    alert(err.message);
  }
}

$("login-btn").addEventListener("click", login);
$("logout-btn").addEventListener("click", logout);
$("upload-form").addEventListener("submit", uploadNote);
$("refresh-btn").addEventListener("click", loadNotes);
$("notes-body").addEventListener("click", onTableClick);

if (!cfg.clientId || !cfg.apiUrl) {
  $("welcome").innerHTML += '<p class="muted">config.js is empty: deploy with GitHub Actions or fill it in locally.</p>';
  $("login-btn").disabled = true;
} else {
  initAuth();
}
