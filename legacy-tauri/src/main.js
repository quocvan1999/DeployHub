const { invoke } = window.__TAURI__.core;

const listEl = document.getElementById("list");
const mainEl = document.getElementById("main");
const formDialog = document.getElementById("form-dialog");
const confirmDialog = document.getElementById("confirm-dialog");
const fName = document.getElementById("f-name");
const fFile = document.getElementById("f-file");
const fFileRow = document.getElementById("f-file-row");
const fError = document.getElementById("f-error");
const formTitle = document.getElementById("form-title");

let connections = [];
let selectedId = null;
let editingId = null; // null = đang tạo mới, có id = đang đổi tên
let pendingDeleteId = null;
const scmStatus = {}; // id -> { ok, message }

async function load() {
  connections = await invoke("list_connections");
  if (!connections.some((c) => c.id === selectedId)) {
    selectedId = connections.length ? connections[0].id : null;
  }
  render();
}

function render() {
  renderList();
  renderMain();
}

function renderList() {
  listEl.innerHTML = "";
  if (connections.length === 0) {
    const li = document.createElement("li");
    li.className = "none";
    li.textContent = "Chưa có thư mục";
    listEl.appendChild(li);
    return;
  }
  for (const c of connections) {
    const li = document.createElement("li");
    li.dataset.id = c.id;
    li.textContent = c.name;
    if (c.id === selectedId) li.classList.add("active");
    listEl.appendChild(li);
  }
}

function renderMain() {
  mainEl.innerHTML = "";
  const c = connections.find((x) => x.id === selectedId);
  if (!c) {
    const p = document.createElement("div");
    p.className = "empty";
    p.style.margin = "auto";
    p.innerHTML = `<strong>Chưa có thư mục kết nối</strong>Bấm + ở thanh bên để thêm một App Service.`;
    mainEl.appendChild(p);
    return;
  }

  mainEl.innerHTML = `
    <div class="toolbar" data-tauri-drag-region>
      <span class="title"></span>
      <div class="toolbar-actions">
        <button data-act="check">Kiểm tra</button>
        <button data-act="rename">Đổi tên</button>
        <button data-act="delete" class="danger">Xoá</button>
      </div>
    </div>
    <div class="content">
      <p class="section-label">Kết nối</p>
      <div class="group">
        <div class="row"><span class="k">Tên thư mục</span><span class="v"></span></div>
        <div class="row"><span class="k">App Service</span><span class="v"></span></div>
        <div class="row"><span class="k">Trạng thái SCM</span><span class="v"><span class="status"><i class="dot"></i><span class="status-text"></span></span></span></div>
      </div>
    </div>`;
  mainEl.querySelector(".title").textContent = c.name;
  const values = mainEl.querySelectorAll(".v");
  values[0].textContent = c.name;
  values[1].textContent = `${c.appName}.azurewebsites.net`;

  const status = mainEl.querySelector(".status");
  const text = mainEl.querySelector(".status-text");
  const s = scmStatus[c.id];
  if (s) {
    status.classList.add(s.ok ? "ok" : "bad");
    text.textContent = s.message;
  } else {
    text.textContent = "Chưa kiểm tra";
  }
}

function openCreate() {
  editingId = null;
  formTitle.textContent = "Tạo thư mục kết nối";
  fFileRow.hidden = false;
  fName.value = "";
  fFile.value = "";
  fError.textContent = "";
  formDialog.showModal();
  fName.focus();
}

function openRename(id) {
  const c = connections.find((x) => x.id === id);
  editingId = id;
  formTitle.textContent = "Đổi tên thư mục";
  fFileRow.hidden = true;
  fName.value = c.name;
  fError.textContent = "";
  formDialog.showModal();
  fName.focus();
}

document.getElementById("add").addEventListener("click", openCreate);
document.getElementById("f-cancel").addEventListener("click", () => formDialog.close());

document.getElementById("form").addEventListener("submit", async (e) => {
  e.preventDefault();
  fError.textContent = "";
  try {
    if (editingId) {
      await invoke("rename_connection", { id: editingId, name: fName.value });
    } else {
      const file = fFile.files[0];
      if (!file) throw "Chọn file publish profile";
      const xml = await file.text();
      const created = await invoke("create_connection", { name: fName.value, profileXml: xml });
      selectedId = created.id;
    }
    formDialog.close();
    await load();
  } catch (err) {
    fError.textContent = String(err);
  }
});

listEl.addEventListener("click", (e) => {
  const li = e.target.closest("li[data-id]");
  if (!li) return;
  selectedId = li.dataset.id;
  render();
});

mainEl.addEventListener("click", async (e) => {
  const btn = e.target.closest("button[data-act]");
  if (!btn || !selectedId) return;
  const act = btn.dataset.act;

  if (act === "rename") {
    openRename(selectedId);
  } else if (act === "delete") {
    const c = connections.find((x) => x.id === selectedId);
    pendingDeleteId = selectedId;
    document.getElementById("c-text").textContent =
      `Xoá “${c.name}” và credential trong Keychain. Không xoá được trên Azure.`;
    confirmDialog.showModal();
  } else if (act === "check") {
    const id = selectedId;
    const status = mainEl.querySelector(".status");
    const text = mainEl.querySelector(".status-text");
    status.className = "status";
    text.textContent = "Đang kiểm tra…";
    try {
      scmStatus[id] = await invoke("check_connection", { id });
    } catch (err) {
      scmStatus[id] = { ok: false, message: String(err) };
    }
    if (selectedId === id) renderMain();
  }
});

confirmDialog.addEventListener("close", async () => {
  if (confirmDialog.returnValue !== "ok" || !pendingDeleteId) return;
  const id = pendingDeleteId;
  pendingDeleteId = null;
  try {
    await invoke("delete_connection", { id });
    delete scmStatus[id];
    if (selectedId === id) selectedId = null;
    await load();
  } catch (err) {
    alert(String(err));
  }
});

load();
