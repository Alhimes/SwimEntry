"use strict";

const main = document.querySelector("#main");
const navigation = document.querySelector("#navigation");
const statusLine = document.querySelector("#status");
const filename = document.querySelector("#file-name");
const toolbarExport = document.querySelector("#toolbar-export");
const icons = {
  overview: '<rect x="3" y="3" width="7" height="7" rx="1"/><rect x="14" y="3" width="7" height="7" rx="1"/><rect x="3" y="14" width="7" height="7" rx="1"/><rect x="14" y="14" width="7" height="7" rx="1"/>',
  program: '<path d="M4 6h16M4 12h16M4 18h16M8 4v4m8 2v4m-5 2v4"/>',
  club: '<path d="M4 20V8l8-5 8 5v12M2 20h20M9 20v-6h6v6M9 10h6"/>',
  people: '<circle cx="10" cy="8" r="3"/><path d="M4 20v-3a4 4 0 0 1 4-4h4a4 4 0 0 1 4 4v3M17 5a3 3 0 0 1 0 6m4 8v-2a4 4 0 0 0-3-4"/>',
  entries: '<rect x="5" y="4" width="14" height="17" rx="2"/><path d="m8 11 2 2 5-5m-7 8h8"/>',
  relays: '<path d="M4 8h15m-4-4 4 4-4 4m5 4H5m4-4-4 4 4 4"/>',
  export: '<path d="M12 3v12m-5-5 5 5 5-5M4 16v4h16v-4"/>',
  check: '<path d="m5 12 4 4 10-10"/>'
};
const tabs = [
  ["overview", "Обзор"], ["program", "Дистанции"], ["club", "Команда"],
  ["people", "Участники"], ["entries", "Старты"], ["relays", "Эстафеты"], ["export", "Сохранение"]
];
const genders = [["F", "Женская"], ["M", "Мужская"], ["N", "Небинарная"], ["X", "Смешанная"]];
const courses = [["SCM", "25 м"], ["LCM", "50 м"], ["SCY", "25 ярдов"], ["SCM16", "16⅔ м"],
  ["SCM20", "20 м"], ["SCM33", "33⅓ м"], ["SCY20", "20 ярдов"], ["SCY27", "27½ ярда"],
  ["SCY33", "33⅓ ярда"], ["SCY36", "36⅔ ярда"], ["SCY40", "40 ярдов"], ["SCY50", "50 ярдов"], ["OPEN", "Открытая вода"]];
const rounds = { TIM: "Заплывы на время", PRE: "Предварительный", FIN: "Финал", SEM: "Полуфинал", FHT: "Быстрые заплывы", SO: "Переплывка", TIMETRIAL: "Контрольный заплыв" };
let state = null;
let tab = "overview";
let editor = null;
let confirmation = null;
let programFilter = "";
let personFilter = "";
let swimmerFilter = "";
let nextRequest = 0;
const pending = new Map();

function esc(value) {
  return String(value == null ? "" : value).replace(/[&<>"']/g, ch => ({
    "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;"
  })[ch]);
}

function icon(name) {
  return '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">' + icons[name] + "</svg>";
}

function button(label, action, value, style, disabled) {
  return '<button type="button" class="button ' + (style || "") + '" data-action="' + esc(action) +
    '" data-value="' + esc(value) + '"' + (disabled ? " disabled" : "") + ">" + esc(label) + "</button>";
}

function options(items, selected, placeholder) {
  const values = placeholder == null ? items : [["", placeholder]].concat(items);
  return values.map(item => '<option value="' + esc(item[0]) + '"' +
    (String(item[0]) === String(selected == null ? "" : selected) ? " selected" : "") + ">" + esc(item[1]) + "</option>").join("");
}

function input(name, label, value, attributes) {
  return '<label>' + esc(label) + '<input name="' + esc(name) + '" value="' + esc(value) + '" ' + (attributes || "") + "></label>";
}

function timeInput(value) {
  const masked = /^\d{2,4}:\d{2}:\d{2}$/.test(value || "");
  return '<div><label>Заявочное время<input name="time" value="' + esc(value) +
    '" maxlength="14" placeholder="00:00:00" inputmode="numeric" spellcheck="false" autocomplete="off"' +
    ' aria-describedby="time-hint"' + (masked ? ' data-masked-time="true"' : "") + '></label>' +
    '<small id="time-hint" class="muted">Минуты, секунды, сотые. Пустое поле — без времени.</small></div>';
}

function maskTimeInput(event) {
  const field = event.target;
  const value = field.value;
  const digitEdit = event.inputType === "insertText" && /^\d+$/.test(event.data || "");
  const maskedEdit = field.dataset.maskedTime && /^[\d:]*$/.test(value) &&
    (digitEdit || (event.inputType || "").startsWith("delete"));
  if (event.isComposing || (!/^\d*$/.test(value) && !maskedEdit)) {
    delete field.dataset.maskedTime;
    return;
  }
  const digits = value.replace(/:/g, "");
  if (digits.length > 8) return;
  field.dataset.maskedTime = "true";

  const minuteWidth = Math.max(2, digits.length - 4);
  const minutes = digits.slice(0, minuteWidth);
  const seconds = digits.slice(minuteWidth, minuteWidth + 2);
  const hundredths = digits.slice(minuteWidth + 2);
  const formatted = minutes + (minutes.length === minuteWidth ? ":" : "") + seconds +
    (seconds.length === 2 ? ":" : "") + hundredths;
  if (formatted === value) return;

  const position = field.selectionStart == null ? value.length : field.selectionStart;
  const before = value.slice(0, position).replace(/:/g, "").length;
  let cursor = 0;
  let seen = 0;
  while (cursor < formatted.length && seen < before) {
    if (formatted[cursor] !== ":") seen += 1;
    cursor += 1;
  }
  if (position === value.length) cursor = formatted.length;
  else if (digitEdit && formatted[cursor] === ":") cursor += 1;
  field.value = formatted;
  field.setSelectionRange(cursor, cursor);
}

function select(name, label, items, selected, placeholder, attributes) {
  return '<label>' + esc(label) + '<select name="' + esc(name) + '" ' + (attributes || "") + ">" +
    options(items, selected, placeholder) + "</select></label>";
}

function heading(title, description) {
  return '<div class="page-head"><h1 tabindex="-1">' + esc(title) + "</h1>" +
    (description ? "<p>" + esc(description) + "</p>" : "") + "</div>";
}

function empty(title, detail, action) {
  return '<div class="panel empty"><h2>' + esc(title) + "</h2><p>" + esc(detail) + "</p>" + (action || "") + "</div>";
}

function table(headers, rows, label) {
  return '<div class="table-wrap" tabindex="0" role="region" aria-label="' + esc(label) + '"><table><thead><tr>' +
    headers.map(title => '<th scope="col">' + esc(title) + "</th>").join("") +
    "</tr></thead><tbody>" + rows.map(row => "<tr>" + row + "</tr>").join("") + "</tbody></table></div>";
}

function status(message, error) {
  if (!message) return;
  statusLine.textContent = message;
  statusLine.dataset.error = String(Boolean(error));
}

function resetView() {
  tab = "overview";
  editor = null;
  confirmation = null;
  programFilter = "";
  personFilter = "";
  swimmerFilter = "";
}

function request(action, payload) {
  if (!window.webkit || !window.webkit.messageHandlers.swimEntry) {
    return Promise.reject(new Error("Откройте редактор через SwimEntry.app."));
  }
  const id = ++nextRequest;
  return new Promise((resolve, reject) => {
    pending.set(id, { resolve, reject });
    window.webkit.messageHandlers.swimEntry.postMessage(Object.assign({ id, action }, payload));
  });
}

window.SwimEntry = {
  update(result) {
    state = result.snapshot;
    resetView();
    render();
    status(result.message, result.error);
  },
  receive(result) {
    const handler = pending.get(result.id);
    if (!handler) return;
    pending.delete(result.id);
    if (result.error) {
      handler.reject(new Error(result.error));
    } else {
      if (result.snapshot) state = result.snapshot;
      status(result.message, result.warning);
      handler.resolve(result);
    }
  },
  notice(result) { status(result.message, result.error); }
};

function render(focus) {
  navigation.innerHTML = tabs.map(([id, title]) =>
    '<button class="nav-button" type="button" data-action="go" data-value="' + id + '"' +
    (tab === id ? ' aria-current="page"' : "") + (!state && id !== "overview" ? " disabled" : "") +
    ">" + icon(id) + "<span>" + title + "</span></button>"
  ).join("");
  filename.textContent = state ? state.filename : "Приглашение не открыто";
  filename.title = filename.textContent;
  toolbarExport.disabled = !state;
  const pages = { overview, program, club, people, entries, relays, exportPage };
  main.innerHTML = (tab === "export" ? pages.exportPage() : pages[tab]());
  if (focus === "form") {
    const element = main.querySelector("form input, form select");
    if (element) element.focus();
  } else if (focus) {
    const title = main.querySelector("h1");
    if (title) title.focus();
  }
}

function go(id) {
  if (!state && id !== "overview") return;
  const changing = tab !== id;
  tab = id;
  editor = null;
  confirmation = null;
  render(changing);
  if (changing) window.scrollTo(0, 0);
}

function venue(course) {
  const item = courses.find(pair => pair[0] === course);
  return item ? item[1] : course;
}

function category(gender) {
  const item = genders.find(pair => pair[0] === gender);
  return item ? item[1] : gender;
}

function flatEvents() { return state.sessions.reduce((all, session) => all.concat(session.events), []); }
function eventFor(id) { return flatEvents().find(event => event.eventid === id); }
function personFor(id) { return state.athletes.find(person => person.athleteid === id); }
function personName(person) { return [person.lastname, person.firstname].filter(Boolean).join(" "); }

function eventName(event, id) {
  return event ? "№ " + event.number + " · " + event.label : "ID " + id;
}
function date(value) {
  if (!value || value < "1900") return "";
  return /^\d{4}-\d{2}-\d{2}$/.test(value) ? value.split("-").reverse().join(".") : value;
}
function eventCount() {
  return state.athletes.reduce((total, athlete) => total + athlete.entries.length, 0);
}

function overview() {
  if (!state) return (
    '<div class="panel welcome"><div class="welcome-copy"><h1 tabindex="-1">Заявка на соревнования</h1>' +
    '<p class="muted">Откройте приглашение организатора в формате LXF или LEF. Добавьте команду, участников и стартовые времена.</p>' +
    '<div class="actions">' + button("Открыть приглашение", "open", "", "primary") + button("Учебный пример", "demo") +
    '</div></div><div class="pool" aria-hidden="true"><span><i></i></span><span><i></i></span><span><i></i></span><span><i></i></span></div></div>'
  );
  const meet = state.meets[state.meetIndex];
  const where = [meet.city, venue(meet.course), date(state.sessions[0] && state.sessions[0].date)].filter(Boolean);
  const title = meet.name.trim() || "Соревнования";
  const stage = [
    ["club", state.club.name || "Команда", state.club.name ? "Открыть" : "Заполнить", Boolean(state.club.name)],
    ["people", "Участники", state.athletes.length ? "Открыть" : "Добавить", state.athletes.length > 0],
    ["entries", "Индивидуальные старты", eventCount() ? "Открыть" : "Выбрать", eventCount() > 0],
    ["export", "Файл организатору", "Перейти", false]
  ];
  return heading("Обзор заявки") +
    (state.meets.length > 1 ? '<div class="controls">' +
    select("meetSelector", "Соревнования в файле", state.meets.map((m, i) => [i, m.name || "Соревнования " + (i + 1)]), state.meetIndex) + "</div>" : "") +
    '<section class="panel meet-block"><h2>' + esc(title) + "</h2>" +
    (where.length ? '<p class="muted">' + where.map(esc).join(" · ") + "</p>" : "") +
    (date(meet.deadline) ? '<p class="muted">Приём заявок до ' + esc(date(meet.deadline)) + "</p>" : "") +
    '<div class="overview-counts">' +
    [["people", state.athletes.length, "Участники"], ["entries", eventCount(), "Старты"], ["relays", state.relays.length, "Эстафеты"]].map(
      ([value, count, label]) => '<button type="button" class="count" data-action="go" data-value="' + value + '"><strong>' + count + "</strong><span>" + label + "</span></button>"
    ).join("") + "</div></section>" +
    '<h2 class="section-title">Подготовка заявки</h2><ul class="journey">' +
    stage.map(([id, text, label, done]) => "<li>" + icon(done ? "check" : id) +
      '<span class="strong">' + esc(text) + "</span>" + button(label, "go", id, "small") + "</li>").join("") + "</ul>";
}

function program() {
  const controls = '<div class="controls">' + select("programSelector", "Сессия",
    state.sessions.map((session, index) => [index, session.name || "Сессия " + session.number]),
    programFilter, "Все сессии") + "</div>";
  const sections = state.sessions.map((session, index) => {
    if (programFilter !== "" && String(index) !== programFilter) return "";
    const title = session.name || "Сессия " + (session.number || index + 1);
    const rows = session.events.map(event => '<td class="number">' + esc(event.number || "—") +
      '</td><td><strong>' + esc(event.label) + '</strong><small class="muted">' +
      esc(rounds[event.round] || event.round) + '</small></td><td>' + esc(category(event.gender) || "—") +
      "</td><td>" + esc(event.daytime || "—") + "</td>");
    return '<section class="panel"><div class="panel-header"><div><h2 class="session-name">' + esc(title) +
      '</h2><small class="muted">' + [date(session.date), session.daytime, venue(session.course)].filter(Boolean).map(esc).join(" · ") +
      "</small></div></div>" + (rows.length ? table(["№", "Дистанция", "Категория", "Время"], rows, title) :
        '<div class="empty">В сессии нет дистанций.</div>') + "</section>";
  }).join("");
  return heading("Дистанции", "Программа соревнований из приглашения организатора.") +
    (state.sessions.length ? controls + sections : empty("Пустая программа", "В приглашении нет сессий с дистанциями."));
}

function formStart(name, title, submitTitle) {
  return '<form class="panel padded form-box spaced" data-form="' + name + '" data-submit="' +
    esc(submitTitle) + '"><h2>' + esc(title) + '</h2><div class="fields">';
}

function formEnd(label) {
  return '</div><div class="form-issue" role="alert"></div><div class="actions"><button type="submit" class="button primary">' +
    esc(label) + "</button>" + button("Отмена", "cancel") + "</div></form>";
}

function club() {
  const c = state.club;
  const active = Boolean(c.name);
  const picker = state.clubNames.length > 1 ? '<div class="controls">' +
    select("clubSelector", "Текущая команда", state.clubNames.map((name, i) => [i, name || "Команда " + (i + 1)]), state.clubIndex) + "</div>" : "";
  let form = "";
  if (editor) {
    const current = editor.kind === "new-club" ? {} : c;
    const contact = current.contact || {};
    const save = "Сохранить команду";
    form = formStart("club", editor.kind === "new-club" ? "Новая команда" : "Редактирование команды", save) +
      '<div class="wide">' + input("name", "Полное название", current.name, "required maxlength=140") + "</div>" +
      input("shortname", "Краткое название", current.shortname, "maxlength=20") +
      input("code", "Код клуба", current.code, "maxlength=30") +
      input("nation", "Код страны", current.nation, 'maxlength=3 placeholder="RUS"') +
      input("region", "Код региона", current.region, "maxlength=30") +
      '</div><h3>Контакт представителя</h3><div class="fields">' +
      input("contact.name", "Имя и фамилия", contact.name, "maxlength=120") +
      input("contact.email", "Электронная почта", contact.email, "type=email maxlength=140") +
      input("contact.phone", "Телефон", contact.phone, "type=tel maxlength=40") +
      input("contact.city", "Город", contact.city, "maxlength=80") +
      formEnd(save);
  }
  const profile = active ? '<section class="panel padded"><h2>' + esc(c.name) + "</h2>" +
    '<p class="muted box-note">' + [c.shortname, c.code, c.nation, c.region].filter(Boolean).map(esc).join(" · ") + "</p>" +
    (c.contact ? '<p class="muted">' + [c.contact.name, c.contact.email, c.contact.phone, c.contact.city].filter(Boolean).map(esc).join(" · ") + "</p>" : "") +
    '<div class="actions">' + button("Изменить команду", "edit-club") + button("Новая команда", "new-club") + "</div></section>" :
    empty("Создайте команду", "В заявке указывают клуб или школу и контакт представителя.", button("Добавить команду", "new-club", "", "primary"));
  return heading("Команда") + picker + form + (!editor ? profile : "");
}

function requireClub() {
  return empty("Сначала заполните команду", "Откройте раздел «Команда», чтобы добавить клуб.", button("К команде", "go", "club", "primary"));
}

function confirmBox() {
  if (!confirmation) return "";
  return '<div class="panel padded confirm"><h2>' + esc(confirmation.title) +
    '</h2><div class="actions">' + button("Удалить", "confirm-remove", "", "danger") +
    button("Отмена", "cancel-remove") + "</div></div>";
}

function people() {
  if (!state.club.name) return heading("Участники") + requireClub();
  const toolbar = '<div class="panel-header">' + input("peopleSearch", "Поиск участников", personFilter, 'placeholder="Фамилия или имя" type=search') +
    button("Добавить участника", "new-person", "", "primary") + "</div>";
  let form = "";
  if (editor) {
    const person = personFor(editor.id) || {};
    const save = "Сохранить участника";
    form = formStart("person", editor.id ? "Редактирование участника" : "Новый участник", save) +
      input("lastname", "Фамилия", person.lastname, "required maxlength=90") +
      input("firstname", "Имя", person.firstname, "required maxlength=90") +
      input("birthdate", "Дата рождения", date(person.birthdate), 'required maxlength=10 placeholder="ДД.ММ.ГГГГ"') +
      select("gender", "Пол", [["F", "Женский"], ["M", "Мужской"], ["N", "Небинарный"]], person.gender, "Выберите…", "required") +
      input("level", "Спортивный разряд", person.level, 'maxlength=20 placeholder="Например, II"') +
      input("license", "Номер лицензии", person.license, "maxlength=40") +
      input("nation", "Код страны", person.nation, "maxlength=3") + formEnd(save);
  }
  return heading("Участники") + confirmBox() + form + '<section class="panel">' + toolbar +
    '<div id="people-list">' + peopleRows() + "</div></section>";
}

function peopleRows() {
  const term = personFilter.trim().toLocaleLowerCase();
  const rows = state.athletes.filter(person => personName(person).toLocaleLowerCase().includes(term)).map(person =>
    '<td><strong>' + esc(personName(person)) + '</strong><small class="muted">' +
    [date(person.birthdate), person.level].filter(Boolean).map(esc).join(" · ") +
    '</small></td><td>' + person.entries.length + '</td><td class="last">' +
    button("Старты", "person-entries", person.athleteid, "small") +
    button("Изменить", "edit-person", person.athleteid, "small") +
    button("Удалить", "remove-person", person.athleteid, "small danger") + "</td>"
  );
  return rows.length ? table(["Участник", "Старты", "Действия"], rows, "Список участников") :
    '<div class="empty">' + (term ? "По вашему запросу никого не найдено." : "В команде пока нет участников.") + "</div>";
}

function groupItems(event) {
  if (!event) return [];
  return event.groups.map(group => {
    const min = parseInt(group.agemin, 10);
    const max = parseInt(group.agemax, 10);
    let label = group.name;
    if (!label) {
      if (min >= 0 && max >= 0) label = min + "–" + max + " лет";
      else if (min >= 0) label = "От " + min + " лет";
      else if (max >= 0) label = "До " + max + " лет";
      else label = "Открытая группа";
    }
    return [group.agegroupid, label + (group.levels ? " · " + group.levels : "")];
  });
}

function entryForm(athlete) {
  const record = editor.event ? athlete.entries.find(item => item.eventid === editor.event) : null;
  const eventList = flatEvents().filter(ev => ev.relaycount === 1 && ev.canEnter &&
    (!ev.gender || ev.gender === "X" || ev.gender === athlete.gender) &&
    !athlete.entries.some(item => item.eventid === ev.eventid));
  const fields = record ? null : select("event", "Дистанция", eventList.map(ev => [ev.eventid, eventName(ev)]), "", "Выберите…", "required");
  const save = "Сохранить старт";
  return formStart("entry", record ? "Редактирование старта" : "Новый старт", save) +
    '<div class="wide">' + (record ? '<p class="strong">' + esc(eventName(eventFor(record.eventid), record.eventid)) + "</p>" : fields) + "</div>" +
    timeInput(record && record.displaytime) +
    select("course", "Бассейн для времени", courses, record && record.entrycourse, "По приглашению") +
    '<div id="group-picker" class="wide">' + entryGroups(record && record.eventid, record && record.agegroupid) + "</div>" +
    formEnd(save);
}

function entryGroups(id, selected) {
  const groupList = groupItems(eventFor(id));
  return groupList.length ? select("group", "Возрастная группа", groupList, selected, "Определить автоматически") : "";
}

function entries() {
  if (!state.club.name) return heading("Старты") + requireClub();
  if (!state.athletes.length) return heading("Старты") +
    empty("Сначала добавьте участника", "Индивидуальные дистанции назначаются участникам.", button("К участникам", "go", "people", "primary"));
  const athlete = personFor(swimmerFilter) || state.athletes[0];
  swimmerFilter = athlete.athleteid;
  const hasAvailable = flatEvents().some(ev => ev.relaycount === 1 && ev.canEnter &&
    (!ev.gender || ev.gender === "X" || ev.gender === athlete.gender) &&
    !athlete.entries.some(item => item.eventid === ev.eventid));
  const chooser = '<div class="controls">' +
    select("swimmerSelector", "Участник", state.athletes.map(person => [person.athleteid, personName(person)]), swimmerFilter) + "</div>";
  const rows = athlete.entries.map(entry => '<td><strong>' +
    esc(eventName(eventFor(entry.eventid), entry.eventid)) + '</strong></td><td class="time">' +
    esc(entry.displaytime) + (entry.entrycourse ? '<small class="muted">' + esc(venue(entry.entrycourse)) + "</small>" : "") +
    '</td><td class="last">' + button("Изменить", "edit-entry", entry.eventid, "small") +
    button("Удалить", "remove-entry", entry.eventid, "small danger") + "</td>");
  return heading("Индивидуальные старты") + chooser + confirmBox() + (editor ? entryForm(athlete) : "") +
    '<section class="panel"><div class="panel-header"><h2>Заявленные дистанции</h2>' +
    button("Добавить старт", "new-entry", "", "primary", !hasAvailable) + "</div>" +
    (rows.length ? table(["Дистанция", "Время", "Действия"], rows, "Заявленные дистанции") :
    '<div class="empty">' + (hasAvailable ? "У участника пока нет стартов." : "В приглашении нет доступных стартов для участника.") + "</div>") + "</section>";
}

function relayDetails(id, team) {
  const event = eventFor(id);
  if (!event) return "";
  const eligible = state.athletes.filter(person => event.gender === "X" || !event.gender || event.gender === person.gender)
    .map(person => [person.athleteid, personName(person)]);
  const selected = team.swimmers || [];
  const slots = Array.from({ length: Math.min(32, event.relaycount) }, (_, index) => {
    const record = selected.find(item => Number(item.number) === index + 1);
    return select("slot" + (index + 1), "Этап " + (index + 1), eligible, record && record.athleteid, "Не назначен");
  });
  const groups = groupItems(event);
  return '<div class="fields">' + (groups.length ? '<div class="wide">' +
    select("group", "Возрастная группа", groups, team.agegroupid, "Выберите группу…") + "</div>" : "") + slots.join("") + "</div>";
}

function relays() {
  if (!state.club.name) return heading("Эстафеты") + requireClub();
  const distances = flatEvents().filter(ev => ev.relaycount > 1 && ev.relaycount <= 32 && ev.canEnter);
  const teams = state.relays;
  const rows = teams.map(team => '<td><strong>' + esc(team.name || "Команда " + team.number) +
    '</strong><small class="muted">' + esc(eventName(eventFor(team.eventid), team.eventid)) +
    '</small></td><td class="time">' + esc(team.displaytime) + '</td><td class="last">' +
    button("Изменить", "edit-relay", team.id, "small") + button("Удалить", "remove-relay", team.id, "small danger") + "</td>");
  let form = "";
  if (editor) {
    const team = teams.find(item => item.id === editor.id) || {};
    const save = "Сохранить эстафету";
    form = formStart("relay", editor.id ? "Редактирование эстафеты" : "Новая эстафета", save) +
      '<div class="wide">' + select("event", "Дистанция", distances.map(ev => [ev.eventid, eventName(ev) + " · " + category(ev.gender)]),
        team.eventid, "Выберите…", "required") + "</div>" +
      input("name", "Название команды", team.name, "maxlength=90") +
      input("number", "Номер команды", team.number || "1", "required type=number min=1 max=999") +
      timeInput(team.displaytime) +
      select("course", "Бассейн для времени", courses, team.entrycourse, "По приглашению") +
      '<div id="relay-details" class="wide">' + relayDetails(team.eventid, team) + "</div>" + formEnd(save);
  }
  return heading("Эстафеты") + confirmBox() + form + '<section class="panel"><div class="panel-header"><h2>Команды на старте</h2>' +
    button("Добавить эстафету", "new-relay", "", "primary", !distances.length) + "</div>" +
    (rows.length ? table(["Команда", "Время", "Действия"], rows, "Эстафетные команды") :
    '<div class="empty">' + (distances.length ? "В заявке пока нет эстафет." : "В приглашении нет эстафетных дистанций.") + "</div>") + "</section>";
}

function exportPage() {
  const ready = Boolean(state.club.name && (eventCount() || state.relays.length));
  const formats = [
    ["LXF", "Файл заявки для организатора.", "Сохранить LXF", "lxf"],
    ["LEF", "Файл LENEX в XML без архива.", "Сохранить LEF", "lef"],
    ["PDF", "Заявочный протокол для просмотра и отправки.", "Сохранить PDF", "pdf"],
    ["CSV", "Таблица стартов для Numbers или Excel.", "Сохранить CSV", "csv"]
  ];
  return heading("Сохранение заявки", state.club.name ? state.club.name + " · " +
       eventCount() + " инд. стартов · " + state.relays.length + " эстафет" : "Добавьте команду и хотя бы один старт.") +
    (!ready && state.club.name ? '<p class="warning">Добавьте хотя бы один индивидуальный или эстафетный старт.</p>' : "") +
    (state.warnings.length ? '<details class="warning"><summary>Проверить перед отправкой (' + state.warnings.length +
      ")</summary><ul>" + state.warnings.map(value => "<li>" + esc(value) + "</li>").join("") + "</ul></details>" : "") +
    '<div class="export-grid">' + formats.map(([title, detail, label, format]) =>
      '<section class="panel padded ' + (format === "lxf" ? "main-export" : "") + '"><h2>' + title + '</h2><p class="muted">' +
      detail + "</p>" + button(label, "export", format, format === "lxf" ? "primary" : "", !ready) + "</section>"
    ).join("") + "</div><div class=\"actions\">" + button("Печать протокола", "export", "print", "", !ready) + "</div>";
}

function edit(kind, id, event) {
  confirmation = null;
  editor = { kind, id: id || "", event: event || "" };
  render("form");
}

function askRemove(action, fields, title) {
  editor = null;
  confirmation = { action, fields, title };
  render();
  main.querySelector('[data-action="cancel-remove"]').focus();
}

document.addEventListener("click", async event => {
  const target = event.target.closest("button[data-action]");
  if (!target || target.disabled) return;
  const action = target.dataset.action;
  const value = target.dataset.value;
  try {
    switch (action) {
      case "go": go(value); break;
      case "open":
      case "demo":
      case "about": await request(action); break;
      case "export": await request(action, { format: value }); break;
      case "new-club":
      case "edit-club":
      case "new-person":
      case "new-entry":
      case "new-relay": edit(action); break;
      case "edit-person":
      case "edit-relay": edit(action, value); break;
      case "edit-entry": edit(action, "", value); break;
      case "person-entries": swimmerFilter = value; go("entries"); break;
      case "cancel": editor = null; render(true); break;
      case "cancel-remove": confirmation = null; render(true); break;
      case "remove-person": askRemove("removeAthlete", { id: value }, "Удалить участника и все его старты?"); break;
      case "remove-entry": askRemove("removeEntry", { athlete: swimmerFilter, event: value }, "Удалить этот старт?"); break;
      case "remove-relay": askRemove("removeRelay", { id: value }, "Удалить эту эстафету?"); break;
      case "confirm-remove":
        await request(confirmation.action, { fields: confirmation.fields });
        confirmation = null;
        render(true);
        break;
    }
  } catch (error) {
    status(error.message, true);
  }
});

document.addEventListener("keydown", event => {
  const field = event.target;
  if (field.name !== "time" || !field.dataset.maskedTime || event.metaKey || event.ctrlKey ||
      event.altKey || field.selectionStart !== field.selectionEnd) return;
  const cursor = field.selectionStart;
  if (event.key === "Backspace" && field.value[cursor - 1] === ":") {
    field.setSelectionRange(cursor - 1, cursor - 1);
  } else if (event.key === "Delete" && field.value[cursor] === ":") {
    field.setSelectionRange(cursor + 1, cursor + 1);
  } else if (event.key === ":" && (field.value[cursor - 1] === ":" || field.value[cursor] === ":")) {
    event.preventDefault();
    if (field.value[cursor] === ":") field.setSelectionRange(cursor + 1, cursor + 1);
  }
});

document.addEventListener("input", event => {
  if (event.target.name === "time") {
    maskTimeInput(event);
    return;
  }
  if (event.target.name !== "peopleSearch") return;
  personFilter = event.target.value;
  main.querySelector("#people-list").innerHTML = peopleRows();
});

document.addEventListener("change", async event => {
  const control = event.target;
  const form = control.closest("form");
  try {
    switch (control.name) {
      case "meetSelector":
        await request("selectMeet", { index: Number(control.value) });
        resetView();
        render(true);
        break;
      case "clubSelector":
        await request("selectClub", { index: Number(control.value) });
        editor = null;
        confirmation = null;
        render(true);
        break;
      case "programSelector":
        programFilter = control.value;
        render();
        main.querySelector('[name="programSelector"]').focus();
        break;
      case "swimmerSelector":
        swimmerFilter = control.value;
        editor = null;
        confirmation = null;
        render();
        main.querySelector('[name="swimmerSelector"]').focus();
        break;
      case "event":
        if (form && form.dataset.form === "entry") main.querySelector("#group-picker").innerHTML = entryGroups(control.value);
        if (form && form.dataset.form === "relay") main.querySelector("#relay-details").innerHTML = relayDetails(control.value, {});
        break;
    }
  } catch (error) {
    status(error.message, true);
  }
});

document.addEventListener("submit", async event => {
  const form = event.target;
  const kind = form.dataset.form;
  if (!kind || !editor) return;
  event.preventDefault();
  const submit = form.querySelector('button[type="submit"]');
  if (submit.disabled) return;
  const fields = {};
  const contact = {};
  for (const [key, value] of new FormData(form)) {
    if (key.startsWith("contact.")) contact[key.slice(8)] = value;
    else fields[key] = value;
  }
  let action;
  const payload = { fields };
  switch (kind) {
    case "club":
      action = "saveClub";
      payload.contact = contact;
      payload.isNew = editor.kind === "new-club";
      break;
    case "person":
      action = "saveAthlete";
      fields.athleteid = editor.id;
      break;
    case "entry":
      action = "saveEntry";
      fields.athlete = swimmerFilter;
      fields.event = editor.event || fields.event;
      break;
    case "relay":
      action = "saveRelay";
      fields.id = editor.id;
      payload.swimmers = Array.from(form.querySelectorAll('[name^="slot"]'), field => field.value);
      break;
  }
  if (!action) return;
  submit.disabled = true;
  try {
    await request(action, payload);
    editor = null;
    render(true);
  } catch (error) {
    form.querySelector(".form-issue").textContent = error.message;
  } finally {
    submit.disabled = false;
  }
});

render();
