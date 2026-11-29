// CryptBridge (https://github.com/burnersen/CryptBridge)
// Copyright (C) 2026 burnersen
// SPDX-License-Identifier: GPL-3.0-only
//
// The page of CryptBridge Rescue: choose the vault folder, enter the keys
// from the emergency sheet, save the files. The decryption itself is in
// crypt.js. Everything shown is set with textContent, never as HTML: file
// names come from the vault and must never be read as markup.

/* global RcloneCrypt */

(() => {
  "use strict";

  const $ = (id) => document.getElementById(id);

  // ---------- language ----------

  const TEXT = {
    en: {
      langSwitch: "Deutsch",
      lead: "Opens a CryptBridge vault (an rclone crypt folder) without CryptBridge and without rclone, and saves its files unlocked.",
      private: "Everything happens on this computer. This page cannot send anything anywhere: its own rules forbid it, and it works without internet. It only reads your vault and never changes it.",
      folderTitle: "The vault folder",
      folderHelp: "Choose the folder that holds the locked files: the vault folder itself, with the scrambled names inside. A copy of it works just as well.",
      pickFolder: "Choose the vault folder",
      pickFiles: "or choose single files",
      cloudTitle: "The vault is in a cloud?",
      cloudHelp: "Download the vault folder first, with the cloud's own program or website (pCloud, Google Drive, OneDrive, Dropbox, MEGA). The files stay locked on the way. Then choose the downloaded folder here. A ZIP file from the cloud has to be unpacked first.",
      keysTitle: "The keys from your emergency sheet",
      keysHelp: "Type the password and the salt exactly as they are printed: upper and lower case count.",
      password: "Password",
      salt: "Salt (password 2)",
      saltHint: "Leave it empty if your emergency sheet says “(none)”.",
      show: "Show",
      hide: "Hide",
      moreTitle: "Other settings (only if your emergency sheet shows other values)",
      moreHelp: "Most vaults use the values below. Change them only if your emergency sheet says so.",
      encryption: "File name encryption",
      dirnames: "Encrypt folder names",
      encoding: "File name encoding",
      suffix: "File ending (only if names are not encrypted)",
      open: "Open the vault",
      filesTitle: "Your files",
      skippedHelp: "These do not belong to the vault, or they were locked with other keys. They are left out.",
      saveAll: "Save everything into a folder …",
      saveAllHint: "Choose an empty folder with enough free space. Files that are already there complete are skipped, so you can simply start again after an interruption.",
      saveAllMissing: "This browser can only save file by file. To save a whole vault, or files larger than about 1 GB, open this file in Microsoft Edge or Google Chrome on a computer.",
      stop: "Stop",
      browseTitle: "Or save single files",
      footer: "Your keys stay in this window only. Close it when you are done.",
      licence: "free software, GPL-3.0, no warranty",
      save: "Save",
      top: "Vault",
      emptyFolder: "(empty folder)",
      needFolder: "Choose the vault folder first (step 1).",
      needPassword: "Enter the password from your emergency sheet.",
      reading: (n) => `Reading the folder … ${n} files so far`,
      chosen: (n, name) => `${n} files in “${name}”.`,
      chosenFiles: (n) => `${n} files chosen.`,
      noFiles: "This folder holds no files.",
      opening: "Opening the vault …",
      noneOpen: "These keys and settings do not open anything in this folder. Nothing was changed.",
      noneOpenHints: "Please check:\n• Password and salt, letter by letter (upper and lower case, 0 and O, 1 and l).\n• Did you choose the vault folder itself, the one with the scrambled names inside, and not a folder above it?\n• Does your emergency sheet show other values under “Other settings”?",
      wrongKeys: "The password or the salt is wrong: the contents of the files do not open with them. Nothing was changed.",
      keysFit: (n, size) => `The keys fit. ${n} files, ${size} in all.`,
      keysFitUnproven: (n, size) => `${n} files, ${size} in all. Whether the keys are right shows when a file is saved: this vault holds no file that could prove them yet.`,
      skipped: (n) => `${n} files or folders could not be opened and are left out`,
      listingMore: (shown, all) => `The first ${shown} of ${all} entries are shown. “Save everything” takes all of them.`,
      insideVault: "Choose a folder outside the vault folder: the unlocked files must not land among the locked ones.",
      saving: (done, all, name) => `${done} of ${all}: ${name}`,
      percent: (p, done, total) => `${p} % (${done} of ${total})`,
      doneAll: (n, skippedN) => `Done. ${n} files saved` + (skippedN ? `, ${skippedN} were already there.` : "."),
      doneProblems: (n, bad) => `${n} files saved, ${bad} could not be saved.`,
      stopped: (n) => `Stopped. ${n} files were saved so far; start again to continue.`,
      problems: (n) => `${n} files with problems`,
      renamed: (from, to) => `“${from}” was saved as “${to}”: this computer does not allow the original name.`,
      errKeys: "does not open with these keys",
      errDamaged: "is damaged or incomplete",
      errFormat: "is not a file locked by rclone",
      errOther: (message) => `could not be saved (${message})`,
      big: (size) => `This file has ${size}. This browser has to hold it in memory completely, which can fail with large files. Try anyway?`,
      savedOne: (name) => `Saved: ${name}`,
      failedOne: (name, why) => `${name} ${why}.`,
    },
    de: {
      langSwitch: "English",
      lead: "Öffnet einen CryptBridge-Tresor (einen rclone-crypt-Ordner) ohne CryptBridge und ohne rclone und speichert seine Dateien entschlüsselt.",
      private: "Alles passiert auf diesem Computer. Diese Seite kann nichts irgendwohin senden: Ihre eigenen Regeln verbieten es, und sie funktioniert ohne Internet. Sie liest Ihren Tresor nur und ändert ihn nie.",
      folderTitle: "Der Tresorordner",
      folderHelp: "Wählen Sie den Ordner mit den verschlüsselten Dateien: den Tresorordner selbst, in dem die unleserlichen Namen liegen. Eine Kopie davon funktioniert genauso.",
      pickFolder: "Tresorordner wählen",
      pickFiles: "oder einzelne Dateien wählen",
      cloudTitle: "Der Tresor liegt in einer Cloud?",
      cloudHelp: "Laden Sie den Tresorordner zuerst herunter, mit dem eigenen Programm oder der Webseite der Cloud (pCloud, Google Drive, OneDrive, Dropbox, MEGA). Die Dateien bleiben dabei verschlüsselt. Wählen Sie dann hier den heruntergeladenen Ordner. Eine ZIP-Datei aus der Cloud muss vorher entpackt werden.",
      keysTitle: "Die Schlüssel von Ihrem Notfallblatt",
      keysHelp: "Tippen Sie Passwort und Salz genau so ein, wie sie gedruckt sind: Groß- und Kleinschreibung zählen.",
      password: "Passwort (Password)",
      salt: "Salz (Salt, password 2)",
      saltHint: "Leer lassen, wenn auf Ihrem Notfallblatt „(none)“ steht.",
      show: "Zeigen",
      hide: "Verbergen",
      moreTitle: "Weitere Einstellungen (nur wenn Ihr Notfallblatt andere Werte zeigt)",
      moreHelp: "Die meisten Tresore nutzen die Werte unten. Ändern Sie sie nur, wenn Ihr Notfallblatt etwas anderes sagt.",
      encryption: "Verschlüsselung der Dateinamen (File name encryption)",
      dirnames: "Ordnernamen verschlüsseln (Encrypt folder names)",
      encoding: "Kodierung der Dateinamen (File name encoding)",
      suffix: "Dateiendung (File ending, nur wenn Namen nicht verschlüsselt sind)",
      open: "Tresor öffnen",
      filesTitle: "Ihre Dateien",
      skippedHelp: "Diese gehören nicht zum Tresor oder wurden mit anderen Schlüsseln verschlüsselt. Sie werden ausgelassen.",
      saveAll: "Alles in einen Ordner speichern …",
      saveAllHint: "Wählen Sie einen leeren Ordner mit genug freiem Platz. Dateien, die dort schon vollständig liegen, werden übersprungen. Nach einer Unterbrechung können Sie also einfach noch einmal starten.",
      saveAllMissing: "Dieser Browser kann nur Datei für Datei speichern. Um einen ganzen Tresor oder Dateien über etwa 1 GB zu speichern, öffnen Sie diese Datei in Microsoft Edge oder Google Chrome auf einem Computer.",
      stop: "Anhalten",
      browseTitle: "Oder einzelne Dateien speichern",
      footer: "Ihre Schlüssel bleiben nur in diesem Fenster. Schließen Sie es, wenn Sie fertig sind.",
      licence: "freie Software, GPL-3.0, ohne Gewähr",
      save: "Speichern",
      top: "Tresor",
      emptyFolder: "(leerer Ordner)",
      needFolder: "Wählen Sie zuerst den Tresorordner (Schritt 1).",
      needPassword: "Geben Sie das Passwort von Ihrem Notfallblatt ein.",
      reading: (n) => `Ordner wird gelesen … bisher ${n} Dateien`,
      chosen: (n, name) => `${n} Dateien in „${name}“.`,
      chosenFiles: (n) => `${n} Dateien gewählt.`,
      noFiles: "Dieser Ordner enthält keine Dateien.",
      opening: "Tresor wird geöffnet …",
      noneOpen: "Diese Schlüssel und Einstellungen öffnen nichts in diesem Ordner. Es wurde nichts verändert.",
      noneOpenHints: "Bitte prüfen Sie:\n• Passwort und Salz, Zeichen für Zeichen (Groß- und Kleinschreibung, 0 und O, 1 und l).\n• Haben Sie den Tresorordner selbst gewählt, also den mit den unleserlichen Namen darin, und nicht einen Ordner darüber?\n• Zeigt Ihr Notfallblatt andere Werte bei den „Weiteren Einstellungen“?",
      wrongKeys: "Das Passwort oder das Salz ist falsch: Der Inhalt der Dateien lässt sich damit nicht öffnen. Es wurde nichts verändert.",
      keysFit: (n, size) => `Die Schlüssel passen. ${n} Dateien, zusammen ${size}.`,
      keysFitUnproven: (n, size) => `${n} Dateien, zusammen ${size}. Ob die Schlüssel stimmen, zeigt sich beim Speichern einer Datei: Dieser Tresor enthält noch keine Datei, die sie beweisen könnte.`,
      skipped: (n) => `${n} Dateien oder Ordner ließen sich nicht öffnen und werden ausgelassen`,
      listingMore: (shown, all) => `Angezeigt werden die ersten ${shown} von ${all} Einträgen. „Alles speichern“ nimmt alle.`,
      insideVault: "Wählen Sie einen Ordner außerhalb des Tresorordners: Die entschlüsselten Dateien dürfen nicht zwischen den verschlüsselten landen.",
      saving: (done, all, name) => `${done} von ${all}: ${name}`,
      percent: (p, done, total) => `${p} % (${done} von ${total})`,
      doneAll: (n, skippedN) => `Fertig. ${n} Dateien gespeichert` + (skippedN ? `, ${skippedN} waren schon da.` : "."),
      doneProblems: (n, bad) => `${n} Dateien gespeichert, ${bad} konnten nicht gespeichert werden.`,
      stopped: (n) => `Angehalten. Bisher wurden ${n} Dateien gespeichert. Starten Sie erneut, um fortzufahren.`,
      problems: (n) => `${n} Dateien mit Problemen`,
      renamed: (from, to) => `„${from}“ wurde als „${to}“ gespeichert: Dieser Computer erlaubt den ursprünglichen Namen nicht.`,
      errKeys: "lässt sich mit diesen Schlüsseln nicht öffnen",
      errDamaged: "ist beschädigt oder unvollständig",
      errFormat: "ist keine von rclone verschlüsselte Datei",
      errOther: (message) => `konnte nicht gespeichert werden (${message})`,
      big: (size) => `Diese Datei hat ${size}. Dieser Browser muss sie vollständig im Arbeitsspeicher halten, was bei großen Dateien scheitern kann. Trotzdem versuchen?`,
      savedOne: (name) => `Gespeichert: ${name}`,
      failedOne: (name, why) => `${name} ${why}.`,
    },
  };

  let lang = (navigator.language || "en").toLowerCase().startsWith("de") ? "de" : "en";
  const t = (key, ...args) => {
    const entry = TEXT[lang][key];
    return typeof entry === "function" ? entry(...args) : entry;
  };

  // refreshers repaint what was written with t() when the language changes.
  const refreshers = [];
  function applyLanguage() {
    document.documentElement.lang = lang;
    for (const element of document.querySelectorAll("[data-t]")) {
      if (element.classList.contains("show")) continue; // painted below
      element.textContent = t(element.dataset.t);
    }
    for (const button of document.querySelectorAll("button.show")) {
      button.textContent = t($(button.dataset.for).type === "password" ? "show" : "hide");
    }
    $("lang").textContent = t("langSwitch");
    for (const refresh of refreshers) refresh();
  }
  $("lang").addEventListener("click", () => {
    lang = lang === "de" ? "en" : "de";
    applyLanguage();
  });

  // ---------- small helpers ----------

  function show(element, visible) {
    element.classList.toggle("hidden", !visible);
  }

  // setState writes a status line; say is a function, so that the line
  // follows a change of language.
  function setState(element, kind, say) {
    element._say = say;
    element._kind = kind;
    paintState(element);
  }
  function paintState(element) {
    if (!element._say) {
      element.textContent = "";
      return;
    }
    element.textContent = element._say();
    element.classList.toggle("bad", element._kind === "bad");
    element.classList.toggle("good", element._kind === "good");
    element.classList.toggle("warn", element._kind === "warn");
  }
  for (const id of ["folder-state", "open-state", "summary", "progress-text", "report-text", "save-all-hint",
    "skipped-title", "problems-title", "listing-more"]) {
    refreshers.push(() => paintState($(id)));
  }

  function formatSize(bytes) {
    const units = ["B", "KB", "MB", "GB", "TB"];
    let value = bytes, unit = 0;
    while (value >= 1000 && unit < units.length - 1) {
      value /= 1000;
      unit++;
    }
    const digits = unit === 0 || value >= 100 ? 0 : 1;
    return value.toLocaleString(lang, { maximumFractionDigits: digits, minimumFractionDigits: 0 }) + " " + units[unit];
  }

  for (const button of document.querySelectorAll("button.show")) {
    button.addEventListener("click", () => {
      const input = $(button.dataset.for);
      input.type = input.type === "password" ? "text" : "password";
      button.textContent = t(input.type === "password" ? "show" : "hide");
    });
  }

  // ---------- step 1: the encrypted files ----------

  // An entry is one encrypted file:
  //   parts: its path below the vault folder, as stored (encrypted names)
  //   size:  its size as stored
  //   open:  () => Promise<File>
  let entries = null;
  let sourceHandle = null; // the chosen folder, where the browser hands one out
  let vaultRoot = null; // the opened vault (see openVault)

  const canPickFolders = typeof window.showDirectoryPicker === "function";

  function folderChosen(found, say) {
    entries = found;
    resetVault();
    if (found.length === 0) setState($("folder-state"), "bad", () => t("noFiles"));
    else setState($("folder-state"), "good", say);
  }

  async function readHandle(dir, parts, found) {
    for await (const [name, handle] of dir.entries()) {
      if (handle.kind === "directory") {
        await readHandle(handle, [...parts, name], found);
      } else {
        const file = await handle.getFile();
        found.push({ parts: [...parts, name], size: file.size, open: () => handle.getFile() });
        if (found.length % 200 === 0) setState($("folder-state"), "", () => t("reading", found.length));
      }
    }
  }

  $("pick-folder").addEventListener("click", async () => {
    if (!canPickFolders) {
      $("input-folder").click();
      return;
    }
    let dir;
    try {
      dir = await window.showDirectoryPicker({ mode: "read" });
    } catch {
      return; // cancelled
    }
    const found = [];
    setState($("folder-state"), "", () => t("reading", 0));
    try {
      await readHandle(dir, [], found);
    } catch (error) {
      setState($("folder-state"), "bad", () => String(error.message || error));
      return;
    }
    sourceHandle = dir;
    folderChosen(found, () => t("chosen", found.length, dir.name));
  });

  $("input-folder").addEventListener("change", (event) => {
    const files = Array.from(event.target.files || []);
    if (files.length === 0) return;
    sourceHandle = null;
    // webkitRelativePath is "chosen folder/sub/file": the first part is the
    // vault folder itself.
    const top = (files[0].webkitRelativePath || "").split("/")[0] || "";
    const found = files.map((file) => {
      const parts = (file.webkitRelativePath || file.name).split("/");
      return { parts: parts.length > 1 ? parts.slice(1) : parts, size: file.size, open: async () => file };
    });
    folderChosen(found, () => t("chosen", found.length, top));
  });

  $("pick-files").addEventListener("click", () => $("input-files").click());
  $("input-files").addEventListener("change", (event) => {
    const files = Array.from(event.target.files || []);
    if (files.length === 0) return;
    sourceHandle = null;
    const found = files.map((file) => ({ parts: [file.name], size: file.size, open: async () => file }));
    folderChosen(found, () => t("chosenFiles", found.length));
  });

  // ---------- step 2: open the vault ----------

  function settingsFromPage() {
    return {
      password: $("password").value,
      salt: $("salt").value,
      filenameEncryption: $("encryption").value,
      directoryNameEncryption: $("dirnames").checked,
      filenameEncoding: $("encoding").value,
      suffix: $("suffix").value.trim(),
    };
  }

  function sourceOf(file) {
    return {
      size: file.size,
      read: async (offset, length) => new Uint8Array(await file.slice(offset, offset + length).arrayBuffer()),
    };
  }

  // The check file CryptBridge keeps in every vault; no file of the user.
  const CHECK_FILE = ".cryptbridge-vault";

  let crypt = null; // the opened vault's keys (RcloneCrypt.open)
  let currentFolder = null;
  let skippedPaths = [];

  function resetVault() {
    crypt = null;
    vaultRoot = null;
    currentFolder = null;
    show($("step-files"), false);
    setState($("open-state"), "", null);
  }

  // buildTree decrypts every name and sorts the files into folders.
  function buildTree() {
    const root = { name: "", parent: null, folders: new Map(), files: [] };
    const dirNames = new Map(); // encrypted folder path -> name or null
    const skipped = [];
    let hasCheckFile = false;

    for (const entry of entries) {
      let folder = root;
      let failed = false;
      let prefix = "";
      for (const part of entry.parts.slice(0, -1)) {
        prefix += "/" + part;
        if (!dirNames.has(prefix)) dirNames.set(prefix, crypt.dirName(part));
        const name = dirNames.get(prefix);
        if (name === null) {
          failed = true;
          break;
        }
        if (!folder.folders.has(name)) folder.folders.set(name, { name, parent: folder, folders: new Map(), files: [] });
        folder = folder.folders.get(name);
      }
      const name = failed ? null : crypt.fileName(entry.parts[entry.parts.length - 1]);
      const size = RcloneCrypt.decryptedSize(entry.size);
      if (name === null || size < 0) {
        skipped.push(entry.parts.join("/"));
        continue;
      }
      if (folder === root && name === CHECK_FILE) {
        hasCheckFile = true;
        continue;
      }
      folder.files.push({ name, size, entry });
    }
    return { root, skipped, hasCheckFile };
  }

  function allFiles(folder, path = [], out = []) {
    for (const file of folder.files) out.push({ file, path });
    for (const sub of folder.folders.values()) allFiles(sub, [...path, sub.name], out);
    return out;
  }

  // proveKeys opens the start of a small file: contents are sealed, so they
  // open with the right keys only. It returns "yes", "no" or "unknown"
  // (no file that could tell).
  async function proveKeys(files) {
    const candidates = files
      .filter(({ file }) => file.size > 0)
      .sort((a, b) => a.file.size - b.file.size)
      .slice(0, 3);
    for (const { file } of candidates) {
      try {
        await crypt.decryptFile(sourceOf(await file.entry.open()), async () => {}, { limit: 1 });
        return "yes";
      } catch (error) {
        if (error && error.kind === "keys") return "no";
        // damaged or unreadable: the next file may tell
      }
    }
    return "unknown";
  }

  async function openVault() {
    resetVault();
    if (!entries || entries.length === 0) {
      setState($("open-state"), "bad", () => t("needFolder"));
      return;
    }
    const settings = settingsFromPage();
    if (settings.password === "") {
      setState($("open-state"), "bad", () => t("needPassword"));
      return;
    }
    setState($("open-state"), "", () => t("opening"));
    // Let the browser paint the line before the keys are worked out.
    await new Promise((resolve) => setTimeout(resolve, 30));
    try {
      crypt = RcloneCrypt.open(settings);
    } catch (error) {
      setState($("open-state"), "bad", () => String(error.message || error));
      return;
    }

    const tree = buildTree();
    const files = allFiles(tree.root);
    if (files.length === 0 && !tree.hasCheckFile) {
      crypt = null;
      const state = $("open-state");
      state.classList.add("pre-line");
      setState(state, "bad", () => t("noneOpen") + "\n\n" + t("noneOpenHints"));
      return;
    }
    const proof = await proveKeys(files);
    if (proof === "no") {
      crypt = null;
      setState($("open-state"), "bad", () => t("wrongKeys"));
      return;
    }

    vaultRoot = tree.root;
    skippedPaths = tree.skipped;
    const total = files.reduce((sum, { file }) => sum + file.size, 0);
    const proven = proof === "yes" || (crypt.namesProveKeys && (files.length > 0 || tree.hasCheckFile));
    setState($("open-state"), "", null);
    setState($("summary"), proven ? "good" : "warn", () =>
      t(proven ? "keysFit" : "keysFitUnproven", files.length, formatSize(total)));
    $("summary").className = "notice " + (proven ? "good" : "warn");

    show($("skipped"), skippedPaths.length > 0);
    setState($("skipped-title"), "", () => t("skipped", skippedPaths.length));
    $("skipped-list").replaceChildren(...skippedPaths.slice(0, 200).map((path) => {
      const item = document.createElement("li");
      item.textContent = path;
      return item;
    }));

    $("save-all").disabled = !canPickFolders || files.length === 0;
    setState($("save-all-hint"), "", () => t(canPickFolders ? "saveAllHint" : "saveAllMissing"));
    show($("progress"), false);
    show($("report"), false);
    showFolder(vaultRoot);
    show($("step-files"), true);
    $("step-files").scrollIntoView({ behavior: "smooth", block: "start" });
  }

  $("open").addEventListener("click", () => {
    $("open").disabled = true;
    openVault().finally(() => { $("open").disabled = false; });
  });
  for (const id of ["password", "salt"]) {
    $(id).addEventListener("keydown", (event) => {
      if (event.key === "Enter") $("open").click();
    });
  }

  // ---------- step 3: look around ----------

  const LISTING_LIMIT = 500;
  const byName = (a, b) => a.name.localeCompare(b.name, undefined, { numeric: true, sensitivity: "base" });

  function showFolder(folder) {
    currentFolder = folder;

    const crumbs = [];
    for (let at = folder; at; at = at.parent) crumbs.unshift(at);
    $("crumbs").replaceChildren(...crumbs.flatMap((crumb, i) => {
      const button = document.createElement("button");
      button.type = "button";
      button.className = "link";
      button.textContent = crumb.parent ? crumb.name : t("top");
      button.addEventListener("click", () => showFolder(crumb));
      if (i === 0) return [button];
      const sep = document.createElement("span");
      sep.className = "sep";
      sep.textContent = "›";
      return [sep, button];
    }));

    const folders = Array.from(folder.folders.values()).sort(byName);
    const files = folder.files.slice().sort(byName);
    const rows = [];
    for (const sub of folders) {
      const row = document.createElement("li");
      const open = document.createElement("button");
      open.type = "button";
      open.className = "folder name";
      open.textContent = "📁 " + sub.name;
      open.addEventListener("click", () => showFolder(sub));
      row.append(open);
      rows.push(row);
    }
    for (const file of files) {
      const row = document.createElement("li");
      const name = document.createElement("span");
      name.className = "name";
      name.textContent = file.name;
      const size = document.createElement("span");
      size.className = "size";
      size.textContent = formatSize(file.size);
      const save = document.createElement("button");
      save.type = "button";
      save.className = "small";
      save.textContent = t("save");
      save.addEventListener("click", () => saveOne(file, save));
      row.append(name, size, save);
      rows.push(row);
    }
    if (rows.length === 0) {
      const row = document.createElement("li");
      row.className = "empty";
      row.textContent = t("emptyFolder");
      rows.push(row);
    }
    $("listing").replaceChildren(...rows.slice(0, LISTING_LIMIT));
    show($("listing-more"), rows.length > LISTING_LIMIT);
    setState($("listing-more"), "", () => t("listingMore", LISTING_LIMIT, rows.length));
  }
  refreshers.push(() => { if (currentFolder) showFolder(currentFolder); });

  // ---------- step 3: save ----------

  function explain(error) {
    if (error && error.kind === "keys") return t("errKeys");
    if (error && error.kind === "damaged") return t("errDamaged");
    if (error && error.kind === "format") return t("errFormat");
    return t("errOther", String((error && error.message) || error));
  }

  // WRITE_BATCH: how much unlocked content is collected before it goes to
  // the disk in one piece. Many small writes are slow.
  const WRITE_BATCH = 4 * 1024 * 1024;

  // decryptTo writes the contents of file through writable (a
  // FileSystemWritableFileStream). The browser keeps the data in a
  // temporary file until close(), so a file never appears half written.
  async function decryptTo(file, writable, options) {
    let pieces = [], held = 0;
    const flush = async () => {
      if (held === 0) return;
      await writable.write(new Blob(pieces));
      pieces = [];
      held = 0;
    };
    try {
      await crypt.decryptFile(sourceOf(await file.entry.open()), async (piece) => {
        pieces.push(piece);
        held += piece.length;
        if (held >= WRITE_BATCH) await flush();
      }, options);
      await flush();
      await writable.close();
    } catch (error) {
      try {
        await writable.abort();
      } catch {
        // nothing to tidy up
      }
      throw error;
    }
  }

  // Names this computer may refuse: Windows forbids some characters and
  // names that other systems allow.
  function safeName(name) {
    let safe = name.replace(/[<>:"/\\|?*\u0000-\u001f]/g, "_").replace(/[. ]+$/, "");
    if (/^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\..*)?$/i.test(safe)) safe = "_" + safe;
    return safe === "" ? "_" : safe;
  }

  // inFolder calls make with the name; if the computer refuses the name, it
  // tries again with a safe one and reports the change.
  async function withName(name, notes, make) {
    try {
      return await make(name);
    } catch (error) {
      const safe = safeName(name);
      if (safe === name || (error.name !== "TypeError" && error.name !== "NotAllowedError")) throw error;
      const result = await make(safe);
      notes.push(() => t("renamed", name, safe));
      return result;
    }
  }

  let stopper = null;

  async function saveAll() {
    let target;
    try {
      target = await window.showDirectoryPicker({ mode: "readwrite" });
    } catch {
      return; // cancelled
    }
    show($("report"), false);
    if (sourceHandle) {
      const inside = (await sourceHandle.isSameEntry(target)) || (await sourceHandle.resolve(target)) !== null;
      if (inside) {
        show($("report"), true);
        $("report-text").className = "notice bad";
        setState($("report-text"), "", () => t("insideVault"));
        show($("problems"), false);
        return;
      }
    }

    const files = allFiles(vaultRoot);
    const totalBytes = files.reduce((sum, { file }) => sum + file.entry.size, 0) || 1;
    const problems = []; // functions that say what went wrong, in the page's language
    let doneBytes = 0, saved = 0, already = 0, failed = 0, stopped = false;

    stopper = new AbortController();
    $("save-all").disabled = true;
    show($("progress"), true);
    const dirs = new Map(); // path -> handle
    dirs.set("", target);

    async function folderFor(path) {
      let key = "", handle = target;
      for (const part of path) {
        key += "/" + part;
        if (!dirs.has(key)) {
          const parent = handle;
          dirs.set(key, await withName(part, problems, (name) => parent.getDirectoryHandle(name, { create: true })));
        }
        handle = dirs.get(key);
      }
      return handle;
    }

    for (let i = 0; i < files.length; i++) {
      if (stopper.signal.aborted) {
        stopped = true;
        break;
      }
      const { file, path } = files[i];
      const label = [...path, file.name].join("/");
      setState($("progress-text"), "", () => t("saving", i + 1, files.length, label));
      const paint = (bytes) => {
        const percent = Math.min(100, Math.floor(((doneBytes + bytes) * 100) / totalBytes));
        $("bar-fill").style.width = percent + "%";
      };
      try {
        const folder = await folderFor(path);
        // Complete already (from an earlier run)? A file is only ever there
        // complete: the browser writes it under its name on close().
        let present = false;
        try {
          const existing = await (await folder.getFileHandle(file.name)).getFile();
          present = existing.size === file.size;
        } catch {
          present = false;
        }
        if (present) {
          already++;
        } else {
          const handle = await withName(file.name, problems, (name) => folder.getFileHandle(name, { create: true }));
          await decryptTo(file, await handle.createWritable(), { onProgress: paint, signal: stopper.signal });
          saved++;
        }
      } catch (error) {
        if (error && error.name === "AbortError") {
          stopped = true;
          break;
        }
        failed++;
        problems.push(() => t("failedOne", label, explain(error)));
      }
      doneBytes += file.entry.size;
      paint(0);
    }

    stopper = null;
    show($("progress"), false);
    $("save-all").disabled = false;
    show($("report"), true);
    $("report-text").className = "notice " + (stopped || failed > 0 ? "warn" : "good");
    setState($("report-text"), "", () => stopped ? t("stopped", saved + already)
      : failed > 0 ? t("doneProblems", saved + already, failed) : t("doneAll", saved, already));
    show($("problems"), problems.length > 0);
    setState($("problems-title"), "", () => t("problems", problems.length));
    const paintProblems = () => $("problems-list").replaceChildren(...problems.slice(0, 500).map((say) => {
      const item = document.createElement("li");
      item.textContent = say();
      return item;
    }));
    paintProblems();
    lastProblems = paintProblems;
  }
  let lastProblems = null;
  refreshers.push(() => { if (lastProblems) lastProblems(); });

  $("save-all").addEventListener("click", () => {
    saveAll().catch((error) => {
      stopper = null;
      show($("progress"), false);
      $("save-all").disabled = false;
      show($("report"), true);
      $("report-text").className = "notice bad";
      setState($("report-text"), "", () => String(error.message || error));
    });
  });
  $("stop").addEventListener("click", () => { if (stopper) stopper.abort(); });

  // MEMORY_WARNING: above this size a browser that cannot write to the disk
  // directly is asked twice.
  const MEMORY_WARNING = 1000 * 1000 * 1000;

  async function saveOne(file, button) {
    button.disabled = true;
    const report = (kind, say) => {
      show($("report"), true);
      show($("problems"), false);
      $("report-text").className = "notice " + kind;
      setState($("report-text"), "", say);
    };
    try {
      if (typeof window.showSaveFilePicker === "function") {
        let handle;
        try {
          handle = await window.showSaveFilePicker({ suggestedName: safeName(file.name) });
        } catch {
          return; // cancelled
        }
        await decryptTo(file, await handle.createWritable(), {});
      } else {
        if (file.size > MEMORY_WARNING && !window.confirm(t("big", formatSize(file.size)))) return;
        const pieces = [];
        await crypt.decryptFile(sourceOf(await file.entry.open()), async (piece) => { pieces.push(piece); }, {});
        const url = URL.createObjectURL(new Blob(pieces, { type: "application/octet-stream" }));
        const link = document.createElement("a");
        link.href = url;
        link.download = file.name;
        document.body.append(link);
        link.click();
        link.remove();
        setTimeout(() => URL.revokeObjectURL(url), 60000);
      }
      report("good", () => t("savedOne", file.name));
    } catch (error) {
      report("bad", () => t("failedOne", file.name, explain(error)));
    } finally {
      button.disabled = false;
    }
  }

  applyLanguage();
})();
