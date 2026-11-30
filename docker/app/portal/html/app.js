// Récupère la liste des cours depuis l'API (même origine, via le reverse proxy : /api/)
(async () => {
  const status = document.getElementById("status");
  const table = document.getElementById("courses");
  try {
    const res = await fetch("/api/courses");
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    const courses = await res.json();
    const tbody = table.querySelector("tbody");
    for (const c of courses) {
      const tr = document.createElement("tr");
      for (const v of [c.code, c.title, c.teacher]) {
        const td = document.createElement("td");
        td.textContent = v; // textContent : pas d'injection HTML
        tr.appendChild(td);
      }
      tbody.appendChild(tr);
    }
    status.hidden = true;
    table.hidden = false;
  } catch (err) {
    status.textContent = `API indisponible (${err.message})`;
  }
})();
