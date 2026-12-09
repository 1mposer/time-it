// The one statement that writes a notification_state row, shared by both push
// jobs so they cannot drift: the perfect-window detector inserts it before an
// alert, the daily digest inserts it for each Perfect date the digest named
// (after APNs accepted the digest). A row means "this device has been told
// about this Perfect day for this activity" — so no alert follows for it.
// ON CONFLICT DO NOTHING: rowCount is 1 only when the row was newly inserted.
const RECORD_NOTIFICATION_SQL =
  'INSERT INTO notification_state (device_id, activity_id, bucket_date) VALUES ($1, $2, $3::date) ON CONFLICT DO NOTHING';

module.exports = { RECORD_NOTIFICATION_SQL };
