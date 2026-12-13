(async function () {
  const cases = [];
  const query = selector => document.querySelector(selector);
  const pause = () => new Promise(resolve => setTimeout(resolve, 25));
  function assert(value, title) {
    if (!value) throw new Error(title);
    cases.push(title);
  }
  async function waitFor(test) {
    for (let attempt = 0; attempt < 160; attempt += 1) {
      if (test()) return;
      await pause();
    }
    throw new Error("Timeout: " + test.toString() + "\n" + query("#status").textContent + "\n" + query("main").textContent);
  }
  function click(selector) {
    const target = query(selector);
    if (!target || target.disabled) throw new Error("Unavailable: " + selector);
    target.click();
  }
  function action(name, value) {
    click('main [data-action="' + name + '"]' + (value ? '[data-value="' + value + '"]' : ""));
  }
  function page(id) { click('#navigation [data-value="' + id + '"]'); }
  function field(name, value) {
    const item = query('main [name="' + name + '"]');
    if (!item) throw new Error("Field unavailable: " + name);
    item.value = value;
    item.dispatchEvent(new Event("input", { bubbles: true }));
    item.dispatchEvent(new Event("change", { bubbles: true }));
  }
  function save() { click('main form button[type="submit"]'); }
  function typeTime(text) {
    const time = query('main [name="time"]');
    time.focus();
    for (const digit of text) {
      if (!document.execCommand("insertText", false, digit)) throw new Error("Cannot type in time input");
    }
    return time.value;
  }
  const link = window.webkit.messageHandlers.swimEntry;

  try {
    await waitFor(() => query("h1"));
    if (query("#file-name").textContent === "invitation.alias.lxf") {
      page("entries");
      field("swimmerSelector", Array.from(query('[name="swimmerSelector"]').options).find(item => item.textContent.includes("Воронова")).value);
      assert(query("main").textContent.includes("00:31:75"), "restore autosaved athlete and entry after relaunch");
    } else {
      action("demo");
      await waitFor(() => query("#file-name").textContent.includes("Учебное приглашение"));
      assert(query("main").textContent.includes("Учебный кубок"), "open demo from empty state");
      click('.toolbar [data-action="open"]');
      await waitFor(() => query("#file-name").textContent === "invitation.alias.lxf");
      assert(query("main").textContent.includes("Учебный кубок"), "import compressed LXF through Open action");
      page("entries");
      assert(query("main td.time").textContent.includes("00:30:42"), "imported LENEX time uses the display format");
      assert(getComputedStyle(document.querySelector(".toolbar")).backgroundColor === "rgb(255, 255, 255)" &&
             getComputedStyle(document.querySelector(".toolbar .primary")).backgroundColor === "rgb(29, 86, 194)",
             "white toolbar and blue primary action");
      page("program");
      assert(query("main").textContent.includes("Утренняя сессия"), "program tab shows sessions");
      field("programSelector", "1");
      assert(query("main").textContent.includes("Дневная сессия") && !query("main").textContent.includes("09:43"), "session filter");
      page("club");
      action("edit-club");
      field("name", "Клуб Вектор");
      field("contact.email", "test@example.org");
      save();
      await waitFor(() => !query("form") && query("main h2").textContent === "Клуб Вектор");
      assert(query("main").textContent.includes("test@example.org"), "save club and contact");
      page("people");
      action("new-person");
      field("lastname", "Воронова");
      field("firstname", "Елена");
      field("birthdate", "01.05.2012");
      field("gender", "F");
      field("level", "II");
      save();
      await waitFor(() => !query("main form") && query("#people-list").textContent.includes("Воронова"));
      assert(query("#people-list").textContent.includes("01.05.2012"), "create athlete");
      field("peopleSearch", "Воронова");
      assert(query("#people-list tbody").children.length === 1, "search athletes");
      action("person-entries");
      action("new-entry");
      field("event", "101");
      field("time", "31:98.1");
      save();
      await waitFor(() => query(".form-issue").textContent.includes("формате"));
      assert(query("form") != null, "invalid time stays editable");
      field("time", "");
      assert(query('[name="time"]').placeholder === "00:00:00", "time field shows the new input format");
      assert(typeTime("00") === "00:", "first colon inserted while typing");
      assert(typeTime("31") === "00:31:", "second colon inserted while typing");
      assert(typeTime("75") === "00:31:75", "compact entry displays the full time");
      const time = query('[name="time"]');
      assert(Math.abs(time.getBoundingClientRect().top - query('[name="course"]').getBoundingClientRect().top) < 1,
        "time and course controls align when the time hint is visible");
      time.setSelectionRange(6, 7);
      assert(typeTime("4") === "00:31:45", "a digit can be replaced without moving separators");
      time.setSelectionRange(6, 7);
      assert(typeTime("7") === "00:31:75", "editing preserves the complete time");
      field("course", "SCM");
      field("group", "11");
      save();
      await waitFor(() => !query("main form") && query("main").textContent.includes("00:31:75"));
      assert(query("main").textContent.includes("вольный стиль"), "save individual start");
      action("edit-entry", "101");
      assert(query('[name="time"]').value === "00:31:75", "editing retains the displayed format");
      action("cancel");
      assert(!query("main form"), "cancel entry edit");
      action("remove-entry", "101");
      action("cancel-remove");
      assert(query("main").textContent.includes("00:31:75"), "cancel deletion preserves start");
      page("relays");
      action("new-relay");
      field("event", "105");
      assert(query('[name="slot4"]') != null, "relay form shows four legs");
      assert(typeTime("020651") === "02:06:51", "relay uses the same digit mask");
      save();
      await waitFor(() => !query("main form") && query("main").textContent.includes("02:06:51"));
      assert(query("main td.time").textContent === "02:06:51", "relay time displays after saving");
      page("overview");
      await waitFor(() => query("main .meet-block"));
      click("#toolbar-export");
      for (const format of ["lxf", "lef", "pdf", "csv", "print"]) {
        action("export", format);
        await waitFor(() => query("#status").textContent.endsWith("reply." + (format === "print" ? "print.pdf" : format)));
        assert(true, "export " + format + " via button");
      }
      click('.sidebar [data-action="about"]');
      await waitFor(() => query("#status").textContent.includes("SwimEntry 1."));
      assert(true, "about action");
      for (const width of [1100, 800, 680, 520]) {
        await request("testResize", { width, height: width === 520 ? 390 : 620 });
        await waitFor(() => Math.abs(window.innerWidth - width) < 3);
        for (const view of ["overview", "program", "club", "people", "entries", "relays", "export"]) {
          page(view);
          assert(document.documentElement.scrollWidth <= window.innerWidth + 1, view + " at " + width + " px");
        }
      }
    }
    link.postMessage({ action: "testFinish", id: 1, message: "PASS\n" + cases.join("\n") });
  } catch (error) {
    link.postMessage({ action: "testFinish", id: 1, message: "FAIL\n" + error.message + "\n" + cases.join("\n") });
  }
})();
