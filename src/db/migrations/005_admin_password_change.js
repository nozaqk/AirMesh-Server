export default {
  version: 5,
  name: "admin_password_change",
  up(db) {
    // Set on the built-in default administrator until its password is changed once.
    db.exec(`
      ALTER TABLE admin_accounts ADD COLUMN must_change_password INTEGER NOT NULL DEFAULT 0;
    `);
  }
};
