"use strict";
// Basket Odds API page: signs in, reads the OpenAPI description and runs the routes.
// Nothing is stored: the user and password live in this closure until the page closes.
(function () {
  var API = "/api/basketodds/v1/";
  var auth = "";
  var glossary = {};
  var canApprove = false;

  function el(tag, cls, text) {
    var n = document.createElement(tag);
    if (cls) n.className = cls;
    if (text !== undefined) n.textContent = text;
    return n;
  }

  function call(path, init) {
    init = init || {};
    init.credentials = "omit";
    init.headers = Object.assign({"Accept": "application/json", "Authorization": auth}, init.headers || {});
    return fetch(API + path, init);
  }

  function getJSON(path) {
    return call(path).then(function (r) {
      if (!r.ok) throw new Error(r.status === 401 ? "user or password not accepted" : path + " answered " + r.status);
      return r.json();
    });
  }

  function say(text) {
    var m = document.getElementById("message");
    m.textContent = text;
    m.hidden = !text;
  }

  // JSON as DOM nodes: keys with a glossary entry get its meaning as a tooltip.
  function render(value, indent) {
    var pad = "  ".repeat(indent);
    var frag = document.createDocumentFragment();
    if (Array.isArray(value)) {
      if (!value.length) { frag.append("[]"); return frag; }
      frag.append("[\n");
      value.forEach(function (v, i) {
        frag.append(pad + "  ");
        frag.append(render(v, indent + 1));
        frag.append(i < value.length - 1 ? ",\n" : "\n");
      });
      frag.append(pad + "]");
      return frag;
    }
    if (value !== null && typeof value === "object") {
      var keys = Object.keys(value);
      if (!keys.length) { frag.append("{}"); return frag; }
      frag.append("{\n");
      keys.forEach(function (k, i) {
        frag.append(pad + "  ");
        var g = Object.prototype.hasOwnProperty.call(glossary, k) ? glossary[k] : null;
        var key = el("span", g ? "key known" : "key", JSON.stringify(k));
        if (g) key.title = g.meaning + "\nHow: " + g.how;
        frag.append(key, ": ");
        frag.append(render(value[k], indent + 1));
        frag.append(i < keys.length - 1 ? ",\n" : "\n");
      });
      frag.append(pad + "}");
      return frag;
    }
    frag.append(el("span", "v-" + (value === null ? "null" : typeof value), JSON.stringify(value)));
    return frag;
  }

  function operation(method, path, op) {
    var box = el("details", "op " + method);
    var sum = el("summary");
    sum.append(el("span", "method", method.toUpperCase()), el("code", "path", path), el("span", "what", op.summary));
    if (op["x-role"] === "planner") sum.append(el("span", "badge", "planner"));
    box.append(sum);
    if (op.description) box.append(el("p", "small", op.description));

    var inputs = {};
    var params = op.parameters || [];
    if (params.length) {
      var table = el("div", "params");
      params.forEach(function (p) {
        var label = el("label");
        label.append(el("span", "pname", p.name + (p.required ? " *" : "")));
        var input = el("input");
        input.value = p.example || "";
        input.placeholder = p.description || "";
        input.setAttribute("aria-label", p.name);
        label.append(input);
        if (p.description) label.append(el("span", "small", p.description));
        table.append(label);
        inputs[p.name] = {p: p, input: input};
      });
      box.append(table);
    }
    var body = null;
    if (op.requestBody) {
      body = el("textarea");
      body.rows = 5;
      body.setAttribute("aria-label", "Request body");
      body.value = JSON.stringify(op.requestBody.content["application/json"].example, null, 2);
      box.append(el("div", "small body-label", "Body (JSON)"), body);
    }
    box.append(el("p", "small", "Answers: " + Object.keys(op.responses).map(function (c) {
      return c + " " + op.responses[c].description;
    }).join("; ")));

    var run = el("button", null, "Try it");
    run.type = "button";
    if (method !== "get" && !canApprove) {
      run.textContent = "Try it (expect 403: only a planner writes)";
    }
    var out = el("div", "out");
    out.setAttribute("aria-live", "polite");
    box.append(run, out);

    run.addEventListener("click", function () {
      var url = path, query = [];
      Object.keys(inputs).forEach(function (name) {
        var p = inputs[name].p, v = inputs[name].input.value.trim();
        if (p.in === "path") url = url.replace("{" + name + "}", encodeURIComponent(v));
        else if (v !== "") query.push(encodeURIComponent(name) + "=" + encodeURIComponent(v));
      });
      url = url.replace(/^\//, "") + (query.length ? "?" + query.join("&") : "");
      var init = {method: method.toUpperCase(), headers: {}};
      if (body) {
        try { JSON.parse(body.value); } catch (e) {
          out.replaceChildren(el("p", "bad", "The body is not valid JSON: " + e.message));
          return;
        }
        init.headers["Content-Type"] = "application/json";
        init.body = body.value;
      }
      var line = init.method + " " + API + url;
      var started = performance.now();
      out.replaceChildren(el("p", "small", line + " ..."));
      call(url, init).then(function (r) {
        var ms = Math.round(performance.now() - started);
        return r.text().then(function (t) {
          var head = el("p", r.ok ? "good" : "bad", r.status + " " + r.statusText + " in " + ms + " ms");
          var pre = el("pre");
          try { pre.append(render(JSON.parse(t), 0)); } catch (e) { pre.textContent = t; }
          out.replaceChildren(el("p", "small", line), head, pre);
        });
      }).catch(function (e) {
        out.replaceChildren(el("p", "bad", "No answer: " + e.message));
      });
    });
    return box;
  }

  function show(spec) {
    var groups = {}, order = [];
    Object.keys(spec.paths).forEach(function (path) {
      Object.keys(spec.paths[path]).forEach(function (method) {
        var op = spec.paths[path][method], tag = op.tags[0];
        if (!groups[tag]) { groups[tag] = []; order.push(tag); }
        groups[tag].push(operation(method, path, op));
      });
    });
    var main = document.getElementById("routes");
    main.replaceChildren();
    order.forEach(function (tag) {
      var section = el("section");
      section.append(el("h2", null, tag));
      groups[tag].forEach(function (n) { section.append(n); });
      main.append(section);
    });
  }

  function download(e) {
    e.preventDefault();
    call("openapi.json").then(function (r) { return r.blob(); }).then(function (b) {
      var a = el("a");
      a.href = URL.createObjectURL(b);
      a.download = "basket-odds-openapi.json";
      document.body.append(a);
      a.click();
      a.remove();
      setTimeout(function () { URL.revokeObjectURL(a.href); }, 1000);
    });
  }

  document.getElementById("speclink").addEventListener("click", download);
  document.getElementById("signin").addEventListener("submit", function (e) {
    e.preventDefault();
    var user = document.getElementById("user").value.trim();
    var password = document.getElementById("password");
    auth = "Basic " + btoa(unescape(encodeURIComponent(user + ":" + password.value)));
    password.value = "";
    say("");
    getJSON("me").then(function (me) {
      canApprove = !!me.canApprove;
      return Promise.all([getJSON("openapi.json"), getJSON("explain")]).then(function (all) {
        glossary = all[1].fields || {};
        var who = document.getElementById("who");
        who.textContent = "Signed in as " + me.user + " (" + me.role + "): " + me.roleMeaning;
        who.hidden = false;
        document.getElementById("specline").hidden = false;
        show(all[0]);
      });
    }).catch(function (err) {
      auth = "";
      document.getElementById("routes").replaceChildren();
      document.getElementById("who").hidden = true;
      say("Could not sign in: " + err.message);
    });
  });
})();
