/**
 * The action adapter. Copy this file into a Case study and start it once, with site.json:
 *
 *   import site from '../site.json';
 *   import { startActions } from './actions.js';
 *   startActions(site);
 *
 * In a demo every flow ends in its confirmation and nothing leaves the page. At launch each flow goes to its endpoint
 * in site.json: a POST, or a link out with the campaign parameters carried over. Every click on a [data-action]
 * control fires track(id) once.
 *
 * Markup it reads:
 *   <a data-action="book-class" href="#book">Book a class</a>        a control that starts an action
 *   <form data-flow="book-class"> … </form>                          the flow for that action
 *     <label for="name">Name</label> <input id="name" name="name" required autocomplete="name">
 *     <p data-error-for="name" hidden></p>                            its inline error
 *     <div data-state="success" hidden role="status"> … </div>        the confirmation, inside the form
 */
const CARRIED = /^(utm_\w+|gclid|fbclid|ttclid)$/;

export function startActions(site, root = document) {
  const launch = site.mode === 'launch' ? site.launch : null;
  const campaign = [...new URLSearchParams(location.search)].filter(([key]) => CARRIED.test(key));

  function track(id) {
    dispatchEvent(new CustomEvent('site:track', { detail: { id } }));
    if (launch?.analytics?.provider === 'umami') window.umami?.track(id);
  }

  root.addEventListener('click', (event) => {
    const control = event.target.closest?.('[data-action]');
    if (control) track(control.dataset.action);
  });

  for (const form of root.querySelectorAll('form[data-flow]')) {
    // The adapter shows its own inline errors, so the browser's bubbles stay out of the art direction.
    form.noValidate = true;
    form.addEventListener('submit', (event) => {
      event.preventDefault();
      submit(form);
    });
    for (const field of fields(form)) {
      field.addEventListener('blur', () => showError(form, field));
      // An error goes as soon as the field is put right, not on the next blur.
      field.addEventListener('input', () => field.getAttribute('aria-invalid') === 'true' && field.validity.valid && showError(form, field));
    }
  }

  async function submit(form) {
    const invalid = fields(form).filter((field) => !showError(form, field));
    if (invalid.length) {
      invalid[0].focus();
      return;
    }
    const endpoint = launch?.endpoints[form.dataset.flow];
    if (endpoint?.send === 'link') {
      const url = new URL(endpoint.url);
      for (const [key, value] of campaign) url.searchParams.set(key, value);
      location.assign(url);
      return;
    }
    if (endpoint?.send === 'post') {
      form.setAttribute('aria-busy', 'true');
      const response = await fetch(endpoint.url, { method: 'POST', body: new FormData(form) }).catch(() => null);
      form.removeAttribute('aria-busy');
      if (!response?.ok) {
        form.dataset.state = 'error';
        return;
      }
    }
    for (const child of form.children) child.hidden = !child.matches('[data-state="success"]');
    form.dataset.state = 'success';
  }

  return { track };
}

const fields = (form) => [...form.elements].filter((el) => el.willValidate);

/** Shows or clears the field's inline error. True when the field is valid. */
function showError(form, field) {
  const message = form.querySelector(`[data-error-for="${field.id}"]`);
  field.setAttribute('aria-invalid', String(!field.validity.valid));
  if (message) {
    message.textContent = field.validity.valid ? '' : field.validationMessage;
    message.hidden = field.validity.valid;
  }
  return field.validity.valid;
}
