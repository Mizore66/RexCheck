// Tailwind supplies the reset (preflight) and a few utilities such as
// sr-only. The design system itself lives in
// app/assets/stylesheets/application.tailwind.css as plain CSS tokens.
module.exports = {
  content: [
    './app/views/**/*.html.erb',
    './app/helpers/**/*.rb',
    './app/javascript/**/*.js',
  ],
  theme: {
    extend: {},
  },
  plugins: [],
}
