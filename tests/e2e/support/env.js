// Shared test settings. The user only exists in the throwaway test database.
module.exports = {
  E2E_EMAIL: process.env.E2E_EMAIL || 'e2e.user@studydemo.example',
  E2E_PASSWORD: process.env.E2E_PASSWORD || 'e2e-password-123',
  PREFIX: 'E2E ',          // every row the tests create starts with this, so teardown can find it
  API: 'http://localhost:3000',
};
