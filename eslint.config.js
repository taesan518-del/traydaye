// https://docs.expo.dev/guides/using-eslint/
const { defineConfig } = require('eslint/config');
const expoConfig = require('eslint-config-expo/flat');

module.exports = defineConfig([
  expoConfig,
  {
    ignores: ['dist/*', 'node_modules/*', '.expo/*', 'ios/*', 'android/*'],
  },
  {
    // Edge Functions run on Deno, which resolves npm: and jsr: specifiers itself.
    files: ['supabase/functions/**/*.ts'],
    rules: { 'import/no-unresolved': 'off' },
  },
  {
    // Maestro runScript files run in Maestro's JavaScript engine.
    files: ['e2e/scripts/**/*.js'],
    languageOptions: {
      globals: { http: 'readonly', json: 'readonly', output: 'writable', EMAIL: 'readonly', SPOTTED: 'readonly' },
    },
  },
]);
