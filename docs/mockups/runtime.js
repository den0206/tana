// Minimal runtime for the static UI mockups in this folder.
// It renders the <x-dc> template in each page with the page's `Component` class:
// {{path}} holes, <sc-for list as>, <sc-if value>, on* handlers, and setState re-renders.
// Props come from data-props defaults, overridden by URL query parameters (?agent=codex).
// Mockup only — not part of the app.
(function () {
  'use strict';

  var hide = document.createElement('style');
  hide.textContent = 'x-dc{display:none}';
  document.head.appendChild(hide);

  var pending = false;
  var logic = null;
  var template = null;
  var mount = null;

  function DCLogic(props) {
    this.props = props || {};
    this.state = {};
  }
  DCLogic.prototype.setState = function (update) {
    var patch = typeof update === 'function' ? update(this.state) : update;
    this.state = Object.assign({}, this.state, patch);
    schedule();
  };
  DCLogic.prototype.forceUpdate = function () { schedule(); };
  DCLogic.prototype.renderVals = function () { return {}; };
  window.DCLogic = DCLogic;

  function schedule() {
    if (pending) return;
    pending = true;
    requestAnimationFrame(function () { pending = false; render(); });
  }

  var HOLE = /\{\{\s*([^}]+?)\s*\}\}/g;
  var WHOLE = /^\s*\{\{\s*([^}]+?)\s*\}\}\s*$/;

  function lookup(path, scope) {
    if (path === 'true') return true;
    if (path === 'false') return false;
    if (/^-?\d+(\.\d+)?$/.test(path)) return Number(path);
    return path.split('.').reduce(function (o, k) { return o == null ? undefined : o[k]; }, scope);
  }

  function interp(str, scope) {
    var whole = str.match(WHOLE);
    if (whole) return lookup(whole[1], scope);
    return str.replace(HOLE, function (_, p) { var v = lookup(p, scope); return v == null ? '' : String(v); });
  }

  function truthy(raw, value) {
    if (raw.indexOf('{{') === -1) return raw !== 'false';
    return value === true || value === 'true';
  }

  function build(node, scope, out) {
    if (node.nodeType === 3) {
      var t = interp(node.nodeValue, scope);
      out.appendChild(document.createTextNode(t == null ? '' : String(t)));
      return;
    }
    if (node.nodeType !== 1) return;
    var tag = node.localName;
    if (tag === 'sc-for') {
      var list = interp(node.getAttribute('list') || '', scope) || [];
      var as = node.getAttribute('as') || 'item';
      list.forEach(function (item, i) {
        var s = Object.create(scope);
        s[as] = item;
        s.$index = i;
        node.childNodes.forEach(function (c) { build(c, s, out); });
      });
      return;
    }
    if (tag === 'sc-if') {
      if (interp(node.getAttribute('value') || '', scope)) node.childNodes.forEach(function (c) { build(c, scope, out); });
      return;
    }
    var svg = node.namespaceURI === 'http://www.w3.org/2000/svg';
    var el = svg ? document.createElementNS(node.namespaceURI, node.tagName) : document.createElement(tag);
    el._h = {};
    el._p = {};
    Array.prototype.forEach.call(node.attributes, function (a) {
      var name = a.name;
      if (name.indexOf('hint-') === 0) return;
      var value = interp(a.value, scope);
      if (name.indexOf('on') === 0) {
        if (typeof value === 'function') el._h[name.slice(2).toLowerCase()] = value;
        return;
      }
      if (name === 'checked' || name === 'disabled' || name === 'selected') {
        var on = truthy(a.value, value);
        el._p[name] = on;
        if (on) el.setAttribute(name, '');
        return;
      }
      if (name === 'value' && tag === 'input') el._p.value = value == null ? '' : String(value);
      el.setAttribute(name, value == null ? '' : String(value));
    });
    node.childNodes.forEach(function (c) { build(c, scope, el); });
    out.appendChild(el);
  }

  function bindHandlers(el, handlers) {
    el._h = handlers;
    Object.keys(handlers).forEach(function (ev) {
      if (el['_l_' + ev]) return;
      el['_l_' + ev] = true;
      el.addEventListener(ev, function (e) { var f = el._h && el._h[ev]; if (f) f(e); });
    });
  }

  function applyProps(el, props) {
    Object.keys(props).forEach(function (k) { if (el[k] !== props[k]) el[k] = props[k]; });
  }

  function patch(oldNode, newNode) {
    if (oldNode.nodeType !== newNode.nodeType || oldNode.nodeName !== newNode.nodeName) {
      if (newNode.nodeType === 1) { bindHandlers(newNode, newNode._h || {}); applyProps(newNode, newNode._p || {}); }
      oldNode.parentNode.replaceChild(newNode, oldNode);
      return;
    }
    if (oldNode.nodeType === 3) {
      if (oldNode.nodeValue !== newNode.nodeValue) oldNode.nodeValue = newNode.nodeValue;
      return;
    }
    Array.prototype.slice.call(oldNode.attributes).forEach(function (a) {
      if (!newNode.hasAttribute(a.name)) oldNode.removeAttribute(a.name);
    });
    Array.prototype.forEach.call(newNode.attributes, function (a) {
      if (oldNode.getAttribute(a.name) !== a.value) oldNode.setAttribute(a.name, a.value);
    });
    bindHandlers(oldNode, newNode._h || {});
    var props = newNode._p || {};
    if (!('checked' in props) && oldNode.type === 'checkbox') props.checked = false;
    if (!('disabled' in props) && 'disabled' in oldNode) props.disabled = false;
    applyProps(oldNode, props);
    var oc = Array.prototype.slice.call(oldNode.childNodes);
    var nc = Array.prototype.slice.call(newNode.childNodes);
    for (var i = 0; i < nc.length; i++) {
      if (i < oc.length) patch(oc[i], nc[i]);
      else { prepare(nc[i]); oldNode.appendChild(nc[i]); }
    }
    for (var j = nc.length; j < oc.length; j++) oldNode.removeChild(oc[j]);
  }

  function prepare(node) {
    if (node.nodeType !== 1) return;
    bindHandlers(node, node._h || {});
    applyProps(node, node._p || {});
    Array.prototype.forEach.call(node.childNodes, prepare);
  }

  function render() {
    var vals;
    try { vals = Object.assign({}, logic.props, logic.renderVals() || {}); } catch (e) { console.error(e); return; }
    var next = document.createElement('div');
    template.childNodes.forEach(function (c) { build(c, vals, next); });
    if (!mount.firstChild) {
      prepare(next);
      while (next.firstChild) mount.appendChild(next.firstChild);
    } else {
      var wrapper = document.createElement('div');
      while (mount.firstChild) wrapper.appendChild(mount.firstChild);
      patch(wrapper, next);
      while (wrapper.firstChild) mount.appendChild(wrapper.firstChild);
    }
  }

  function camel(s) { return s.replace(/-([a-z])/g, function (_, c) { return c.toUpperCase(); }); }

  function boot() {
    template = document.querySelector('x-dc');
    var script = document.querySelector('script[type="text/x-dc"]');
    if (!template || !script) return;
    var helmet = template.querySelector('helmet');
    if (helmet) {
      Array.prototype.slice.call(helmet.children).forEach(function (c) { document.head.appendChild(c); });
      helmet.remove();
    }
    var props = {};
    try {
      var spec = JSON.parse(script.getAttribute('data-props') || '{}');
      Object.keys(spec).forEach(function (k) { if (k[0] !== '$' && 'default' in spec[k]) props[k] = spec[k].default; });
    } catch (e) { console.error(e); }
    new URLSearchParams(location.search).forEach(function (v, k) { props[camel(k)] = v; });
    var Component = new Function('DCLogic', script.textContent + '\nreturn Component;')(DCLogic);
    logic = new Component(props);
    mount = document.createElement('div');
    template.parentNode.insertBefore(mount, template);
    template.remove();
    render();
  }

  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', boot);
  else boot();
})();
