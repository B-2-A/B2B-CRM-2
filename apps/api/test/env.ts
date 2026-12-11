// Runs before every test file. Tests always use the dedicated crm_test database.
process.env.PG_DATABASE = 'crm_test';
process.env.LOG_LEVEL = 'silent';
process.env.AUTH_RATE_LIMIT = process.env.AUTH_RATE_LIMIT ?? '1000';
process.env.NODE_ENV = 'test';
