-- ============================================================================
-- EventHive — assignment queries (queries.sql)
-- ----------------------------------------------------------------------------
-- Run against eventhive_db after schema.sql and seed.sql:
--     psql -U postgres -d eventhive_db -f queries.sql
--
-- Exactly four queries, in assignment order.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- Query 1 — Booking history
-- INNER JOIN across users, bookings and events. Cancelled bookings are kept
-- because no status filter is applied. Ordered by booking id ascending.
-- ----------------------------------------------------------------------------
SELECT
    b.id           AS booking_id,
    u.name         AS attendee_name,
    e.id           AS event_id,
    e.title        AS event_title,
    b.tickets_booked,
    b.total_price,
    b.status
FROM bookings AS b
INNER JOIN users  AS u ON u.id = b.attendee_id
INNER JOIN events AS e ON e.id = b.event_id
ORDER BY b.id ASC;

-- ----------------------------------------------------------------------------
-- Query 2 — Events with no booking history
-- NOT EXISTS is true only when no bookings row (confirmed OR cancelled)
-- references the event. An event whose only bookings are cancelled still has
-- booking history, so it is NOT returned.
-- ----------------------------------------------------------------------------
SELECT
    e.id   AS event_id,
    e.title,
    e.category
FROM events AS e
WHERE NOT EXISTS (
    SELECT 1
    FROM bookings AS b
    WHERE b.event_id = e.id
)
ORDER BY e.id ASC;

-- ----------------------------------------------------------------------------
-- Query 3 — Available tech events on or after 1 February 2027, 09:00 (+06)
-- Three filters: category is 'tech' AND seats are still available AND the
-- event date is on/after the cutoff. Earliest event first, then lowest id.
-- ----------------------------------------------------------------------------
SELECT
    e.id              AS event_id,
    e.title,
    e.available_seats,
    e.price
FROM events AS e
WHERE e.category = 'tech'
  AND e.available_seats > 0
  AND e.date >= TIMESTAMPTZ '2027-02-01 09:00:00+06'
ORDER BY e.date ASC, e.id ASC;

-- ----------------------------------------------------------------------------
-- Query 4 — Ticket sales and revenue per event (confirmed bookings only)
-- WHERE keeps confirmed bookings only, so cancelled bookings never count
-- toward confirmed_bookings, tickets_sold or revenue.
-- GROUP BY uses event id + title: two different events may share a title.
-- HAVING keeps only events with more than two confirmed bookings.
-- ----------------------------------------------------------------------------
SELECT
    e.id                  AS event_id,
    e.title,
    COUNT(*)              AS confirmed_bookings,
    SUM(b.tickets_booked) AS tickets_sold,
    SUM(b.total_price)    AS revenue
FROM events AS e
INNER JOIN bookings AS b ON b.event_id = e.id
WHERE b.status = 'confirmed'
GROUP BY e.id, e.title
HAVING COUNT(*) > 2
ORDER BY revenue DESC, e.id ASC;
