'use strict';

// Gives the whiteboard backend its own database inside the shared Postgres
// instance and applies its golang-migrate SQL files. Versions land in
// schema_migrations so a later `migrate up` from the repo agrees with this.
const fs = require('node:fs');
const path = require('node:path');
const { Client } = require('pg');

async function ensureDatabase(url, target) {
  const admin = new URL(url);
  admin.pathname = '/postgres';
  const client = new Client({ connectionString: admin.toString() });
  await client.connect();
  try {
    const { rowCount } = await client.query('SELECT 1 FROM pg_database WHERE datname = $1', [target]);
    if (rowCount === 0) {
      await client.query('CREATE DATABASE "' + target.replace(/"/g, '""') + '"');
      console.log('created database ' + target);
    } else {
      console.log('database ' + target + ' already exists');
    }
  } finally {
    await client.end();
  }
}

async function applyMigrations(url) {
  const dir = path.join(__dirname, '..', 'apps-bin', 'whiteboard', 'migrations');
  const files = fs.readdirSync(dir).filter((f) => f.endsWith('.up.sql')).sort();
  const client = new Client({ connectionString: url });
  await client.connect();
  try {
    await client.query('CREATE TABLE IF NOT EXISTS schema_migrations (version bigint primary key, dirty boolean not null default false)');
    const applied = new Set((await client.query('SELECT version FROM schema_migrations')).rows.map((r) => String(r.version)));
    let latest = applied.size ? Math.max(...[...applied].map(Number)) : 0;
    for (const file of files) {
      const version = Number(file.split('_')[0]);
      // schema_migrations holds only the current version, so compare
      // against the highest applied one instead of exact membership.
      if (version <= latest) continue;
      const sql = fs.readFileSync(path.join(dir, file), 'utf8');
      await client.query('BEGIN');
      try {
        await client.query(sql);
        await client.query('COMMIT');
        latest = Math.max(latest, version);
        console.log('applied migration ' + file);
      } catch (error) {
        await client.query('ROLLBACK');
        throw error;
      }
    }
    // golang-migrate keeps exactly one row holding the current version; the
    // backend re-checks on boot, so leave the table in that shape.
    await client.query('TRUNCATE schema_migrations');
    await client.query('INSERT INTO schema_migrations (version, dirty) VALUES ($1, false)', [latest]);
    console.log('schema at version ' + latest);
  } finally {
    await client.end();
  }
}

async function main() {
  const url = process.env.WHITEBOARD_DATABASE_URL || process.env.DATABASE_URL;
  if (!url) throw new Error('DATABASE_URL is required');
  const target = new URL(url).pathname.replace(/^\//, '');
  await ensureDatabase(url, target);
  await applyMigrations(url);
  console.log('whiteboard database ready');
}

main().catch((error) => {
  console.error('whiteboard bootstrap failed', error);
  process.exit(1);
});