"use strict";
type Task = { id: number; title: string; done: boolean };
type Filter = "all" | "active" | "completed";

function $<T extends HTMLElement = HTMLElement>(selector: string): T {
  const element = document.querySelector<T>(selector);
  if (!element) throw new Error(`Missing UI element: ${selector}`);
  return element;
}
let tasks: Task[] = [];
let filter: Filter = "all";
let busy = false;

async function api<T>(path: string, options: RequestInit = {}): Promise<T> {
  const response = await fetch(path, { ...options, cache: "no-store" });
  if (!response.ok) {
    const body: { error?: string } = await response.json().catch(() => ({}));
    throw new Error(body.error || `Request failed (${response.status})`);
  }
  return (response.status === 204 ? null : await response.json()) as T;
}

function setConnection(online: boolean) {
  const indicator = $("#connection");
  indicator.textContent = online ? "Server connected" : "Server unavailable";
  indicator.className = "connection " + (online ? "online" : "offline");
}
function render() {
  const completed = tasks.filter(t => t.done).length;
  $("#total").textContent = String(tasks.length);
  $("#active").textContent = String(tasks.length - completed);
  $("#completed").textContent = String(completed);
  const visible = tasks.filter(t => filter === "all" || (filter === "completed" ? t.done : !t.done));
  $("#shown").textContent = `${visible.length} shown`;
  document.querySelectorAll<HTMLButtonElement>("[data-filter]").forEach(button => button.setAttribute("aria-pressed", String(button.dataset.filter === filter)));
  const list = $("#tasks");
  list.replaceChildren();
  visible.forEach(task => {
    const item = document.createElement("li");
    item.className = "task" + (task.done ? " completed" : "");
    const toggle = document.createElement("button");
    toggle.className = "toggle";
    toggle.type = "button";
    toggle.setAttribute("aria-label", `Mark ${task.title} ${task.done ? "active" : "completed"}`);
    toggle.setAttribute("aria-pressed", String(task.done));
    toggle.textContent = task.done ? "✓" : "";
    toggle.disabled = busy;
    toggle.addEventListener("click", () => run(async () => {
      await api(`/api/tasks/${task.id}`, { method: "PATCH", headers: { "Content-Type": "application/json" }, body: JSON.stringify({done: !task.done}) });
    }));
    const title = document.createElement("span");
    title.className = "task-title";
    title.textContent = task.title;
    const remove = document.createElement("button");
    remove.className = "remove";
    remove.type = "button";
    remove.setAttribute("aria-label", `Delete ${task.title}`);
    remove.textContent = "×";
    remove.disabled = busy;
    remove.addEventListener("click", () => run(() => api(`/api/tasks/${task.id}`, {method: "DELETE"})));
    item.append(toggle, title, remove);
    list.append(item);
  });
  $("#empty").hidden = visible.length !== 0;
  $("#empty strong").textContent = tasks.length ? "No matching tasks" : "No tasks yet";
  $("#empty p").textContent = tasks.length ? "Choose another filter to see your tasks." : "Add a task to get started.";
  $<HTMLButtonElement>("#add").disabled = busy;
}

async function refresh() {
  tasks = await api<Task[]>("/api/tasks");
  setConnection(true);
}
async function run(operation: () => Promise<unknown>): Promise<void> {
  if (busy) return;
  busy = true;
  $("#error").hidden = true;
  render();
  try {
    await operation();
  } catch (error) {
    $("#error").textContent = error instanceof Error ? error.message : String(error);
    $("#error").hidden = false;
  }
  try {
    await refresh();
  } catch (error) {
    setConnection(false);
    $("#error").textContent = "Unable to load tasks. Refresh the page to retry.";
    $("#error").hidden = false;
  } finally {
    busy = false;
    render();
  }
}

$("#today").textContent = new Intl.DateTimeFormat(undefined, { dateStyle: "long" }).format(new Date());
document.querySelectorAll<HTMLButtonElement>("[data-filter]").forEach(button => button.addEventListener("click", () => {
  const value = button.dataset.filter;
  if (value !== "all" && value !== "active" && value !== "completed") return;
  filter = value;
  render();
}));
$("#create-form").addEventListener("submit", event => {
  event.preventDefault();
  const input = $<HTMLInputElement>("#title");
  const title = input.value.trim();
  run(async () => {
    if (!title || new TextEncoder().encode(title).length > 200) throw new Error("Enter a title of 1–200 UTF-8 bytes.");
    await api("/api/tasks", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ title }) });
    input.value = "";
    filter = "all";
  });
});
run(async () => {});
