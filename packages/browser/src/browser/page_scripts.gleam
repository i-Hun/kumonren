//// The JavaScript that the browser runs for the hub. It is data for the
//// browser, as SQL is for the database. Values reach it only as arguments.

/// Empties every password that the hub has typed, also after a cut-off command.
pub const empty =
  "
document.querySelectorAll('[data-kumonren-secret]').forEach(function (e) {
  var value = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value');
  value.set.call(e, '');
  e.removeAttribute('value');
  e.dispatchEvent(new Event('input', { bubbles: true }));
});
return {};
"

pub const where =
  "return { url: location.href, origin: location.origin, title: document.title };"

/// What a person is told before they allow a call. Never a value of a field.
pub const describe =
  "
var label = '';
if (arguments[0]) {
  var e = document.querySelector('[data-kumonren-ref=\"' + Number(arguments[0]) + '\"]');
  if (!e) return { error: 'unknown ref: call browser_read again' };
  label = String(e.getAttribute('aria-label') ||
    (e.labels && e.labels[0] && e.labels[0].innerText) || e.innerText ||
    e.placeholder || e.name || e.title || e.tagName.toLowerCase()).trim();
}
return { url: location.href, origin: location.origin, label: label.slice(0, 1100) };
"

/// An approved call acts only where the person saw it: checked in the script
/// that acts, so that no redirect comes between them.
const bound =
  "
var origin = arguments[arguments.length - 1];
if (origin && location.origin !== origin) return { error: 'the page is no longer at ' + origin + ': call browser_read again' };
"

pub const ready = "return document.readyState;"

/// The texts are longer than the model gets: the password is hidden before
/// they are cut.
pub const read =
  "
document.querySelectorAll('[data-kumonren-ref]').forEach(function (e) {
  e.removeAttribute('data-kumonren-ref');
});
var all = document.querySelectorAll(
  'a,button,input,textarea,select,[role=button],[role=link],[onclick]');
var found = [];
for (var i = 0; i < all.length && found.length < 150; i++) {
  var e = all[i];
  var box = e.getBoundingClientRect();
  var style = getComputedStyle(e);
  if (e.type === 'hidden' || box.width === 0 || box.height === 0 ||
      style.visibility === 'hidden' || style.display === 'none') continue;
  var ref = found.length + 1;
  e.setAttribute('data-kumonren-ref', ref);
  var secret = e.type === 'password' || e.hasAttribute('data-kumonren-secret');
  var label = e.getAttribute('aria-label') ||
    (e.labels && e.labels[0] && e.labels[0].innerText) || e.innerText ||
    e.placeholder || e.name || e.title || '';
  found.push({
    ref: ref,
    tag: e.tagName.toLowerCase(),
    type: typeof e.type === 'string' ? e.type : '',
    label: String(label).trim().slice(0, 100),
    value: secret || typeof e.value !== 'string' ? '' : e.value.slice(0, 100)
  });
}
return {
  url: location.href,
  title: document.title,
  text: (document.body ? document.body.innerText : '').slice(0, 13100),
  elements: found
};
"

pub const click = bound <> "
var e = document.querySelector('[data-kumonren-ref=\"' + Number(arguments[0]) + '\"]');
if (!e) return { error: 'unknown ref: call browser_read again' };
setTimeout(function () { e.click(); }, 50);
return {};
"

pub const type_text = bound <> "
var e = document.querySelector('[data-kumonren-ref=\"' + Number(arguments[0]) + '\"]');
if (!e) return { error: 'unknown ref: call browser_read again' };
var text = arguments[1];
e.focus();
if (e instanceof HTMLInputElement || e instanceof HTMLTextAreaElement ||
    e instanceof HTMLSelectElement) {
  Object.getOwnPropertyDescriptor(Object.getPrototypeOf(e), 'value').set.call(e, text);
} else if (e.isContentEditable) {
  e.textContent = text;
} else {
  return { error: 'this element takes no text' };
}
e.dispatchEvent(new Event('input', { bubbles: true }));
e.dispatchEvent(new Event('change', { bubbles: true }));
if (arguments[2]) setTimeout(function () {
  if (e.form) return e.form.requestSubmit();
  ['keydown', 'keypress', 'keyup'].forEach(function (kind) {
    e.dispatchEvent(new KeyboardEvent(kind,
      { key: 'Enter', code: 'Enter', keyCode: 13, bubbles: true }));
  });
}, 50);
return {};
"

/// The origin is checked in the same script that fills, so that no redirect
/// comes between them.
pub const sign_in =
  "
var origin = arguments[0], username = arguments[1], password = arguments[2];
if (location.origin !== origin) return { error: 'the page is no longer at ' + origin };
function shown(e) {
  var box = e.getBoundingClientRect();
  var style = getComputedStyle(e);
  return box.width > 0 && box.height > 0 && style.visibility !== 'hidden' &&
    style.display !== 'none' && !e.disabled && !e.readOnly;
}
function fill(e, text) {
  e.focus();
  Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(e, text);
  e.dispatchEvent(new Event('input', { bubbles: true }));
  e.dispatchEvent(new Event('change', { bubbles: true }));
}
function named(e) { return ['text', 'email', 'tel'].indexOf(e.type) >= 0; }
var inputs = Array.prototype.slice.call(document.querySelectorAll('input')).filter(shown);
var secret = inputs.filter(function (e) { return e.type === 'password'; })[0];
var name = secret
  ? inputs.slice(0, inputs.indexOf(secret)).filter(named).pop()
  : inputs.filter(function (e) {
      return named(e) && (e.type === 'email' ||
        /user|email|login/i.test(e.name + ' ' + e.id + ' ' + e.autocomplete));
    })[0];
if (!secret && !name) return { error: 'this page has no visible sign-in field' };
var filled = [];
if (name) { fill(name, username); filled.push('username'); }
if (secret) {
  secret.setAttribute('data-kumonren-secret', '');
  fill(secret, password);
  filled.push('password');
}
var last = secret || name;
setTimeout(function () {
  if (last.form) return last.form.requestSubmit();
  var button = Array.prototype.slice.call(
    document.querySelectorAll('button, input[type=submit]')).filter(shown)[0];
  if (button) button.click();
}, 50);
return { filled: filled };
"
