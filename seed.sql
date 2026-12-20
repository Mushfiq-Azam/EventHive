-- ============================================================================
-- EventHive — official sample dataset (seed.sql)
-- ----------------------------------------------------------------------------
-- Source of truth: QUERY.md ("B8A3 · Sample data and expected query results").
-- Run AFTER schema.sql, as the same database user that created the schema
-- (the table owner):
--     psql -U postgres -d eventhive_db -f seed.sql
--
-- WARNING: this script resets the three EventHive tables (TRUNCATE) and loads
-- the official sample dataset with its fixed IDs. It does not touch any other
-- table in the database.
--
-- How the dataset is loaded
--   * 5 users  : 2 organizers (ids 1-2) and 3 attendees (ids 3-5), with the
--                official dummy bcrypt password hashes from QUERY.md.
--   * 7 events : ids 101-107. Events 101 and 104 share the title
--                'SQL Bootcamp' on purpose (event titles are not unique).
--                available_seats is omitted on INSERT, so every new event
--                starts with all seats available (the BEFORE INSERT trigger
--                sets available_seats = total_seats).
--   * 15 bookings (ids 1-15): 12 confirmed + 3 cancelled. Confirmed bookings
--     reserve seats through the normal trigger, so available_seats ends up at
--     the official values (101:6, 102:5, 103:20, 104:0, 105:25, 106:15, 107:5).
--     Cancelled bookings reserve no seats.
--   * Event 104 changed its price from 300.00 to 350.00 after booking 7.
--     Bookings 4 and 7 keep their historical totals (300.00 and 600.00), which
--     differ from tickets x current price (350.00 per ticket). The
--     transaction-local import mode below lets the table owner preserve the
--     official total_price values; ordinary callers cannot use it (see
--     fn_bookings_before_insert in schema.sql).
-- ============================================================================

BEGIN;

-- Controlled historical import mode: honoured only for the owner of the
-- bookings table and only inside this transaction. It preserves the official
-- total_price values supplied for the bookings (needed for Event 104).
SELECT set_config('eventhive.import_mode', 'on', true);

TRUNCATE TABLE bookings, events, users RESTART IDENTITY;

-- ----------------------------------------------------------------------------
-- users (5) — official rows from QUERY.md, including its dummy password hashes
-- ----------------------------------------------------------------------------
INSERT INTO users (id, name, email, password, role)
VALUES
    (1, 'Farah Ahmed', 'farah@example.com', '$2y$10$r.R4w8cxfN2s6DvMXL/Kke7.iLPmUeHWwspXppxKuOI/X97vLWkNq', 'organizer'),
    (2, 'Sami Khan',   'sami@example.com',  '$2y$10$llOw4OXGa8o8SyjsPUumwOs5qm1TXhevkuKA5D7v3rxasLuZBF0FG', 'organizer'),
    (3, 'Nadia Islam', 'nadia@example.com', '$2y$10$jwSUz3GemSwvq0VPFLR5O.DdJiA0UXBh5Lq0py/OXz8jVgjm89J42', 'attendee'),
    (4, 'Arif Rahman', 'arif@example.com',  '$2y$10$ZsYsdQOoi26dCOge9JzlAOUCD9mt7BKJG45rKSAikeDRw1iJJdO7m', 'attendee'),
    (5, 'Jui Roy',     'jui@example.com',   '$2y$10$/0Tos9aGhI5DiD6dbmLFT.9zSxEjQc1LVOSf36gKd19eUXODC7GnS', 'attendee');

-- ----------------------------------------------------------------------------
-- events (7) — official rows. available_seats is omitted on purpose: the
-- BEFORE INSERT trigger sets it to total_seats, so every new event starts
-- with all seats available; the confirmed bookings below then reserve seats.
-- ----------------------------------------------------------------------------
INSERT INTO events (id, title, description, category, date, location, total_seats, price, organizer_id)
VALUES
    (101, 'SQL Bootcamp',   'Practice joins and grouping.',     'tech',     TIMESTAMPTZ '2027-02-12 10:00:00+06', 'Dhaka',      12, 500.00, 1),
    (102, 'Acoustic Night', 'Live acoustic music.',             'music',    TIMESTAMPTZ '2027-02-08 18:00:00+06', 'Dhaka',      10, 800.00, 2),
    (103, 'Git Workshop',   'Learn Git with a team.',           'tech',     TIMESTAMPTZ '2027-02-01 09:00:00+06', 'Online',     20,   0.00, 1),
    (104, 'SQL Bootcamp',   'Explore relational databases.',    'tech',     TIMESTAMPTZ '2027-02-20 10:00:00+06', 'Chattogram',  6, 350.00, 2),
    (105, 'Design Lab',     'Build a design system.',           'workshop', TIMESTAMPTZ '2027-02-18 15:00:00+06', 'Khulna',     25, 350.00, 1),
    (106, 'Cloud Basics',   'Learn cloud fundamentals.',        'tech',     TIMESTAMPTZ '2027-01-31 14:00:00+06', 'Online',     15, 250.00, 2),
    (107, 'Photo Walk',     'Practice outdoor photography.',    'workshop', TIMESTAMPTZ '2027-02-14 08:00:00+06', 'Sylhet',     10, 600.00, 2);

-- ----------------------------------------------------------------------------
-- bookings (15) — official rows with their official total_price values.
--   * 12 confirmed bookings reserve seats (available_seats is reduced).
--   * 3 cancelled bookings (ids 5, 10, 12) reserve no seats.
--   * Event 104: bookings 4 and 7 were made at the old price 300.00
--     (300.00 and 600.00); bookings 9 and 11 use the current price 350.00
--     (350.00 and 700.00). The import mode set above preserves these values.
-- ----------------------------------------------------------------------------
INSERT INTO bookings (id, event_id, attendee_id, tickets_booked, total_price, status)
VALUES
    ( 1, 101, 3, 2, 1000.00, 'confirmed'),
    ( 2, 102, 4, 4, 3200.00, 'confirmed'),
    ( 3, 101, 2, 1,  500.00, 'confirmed'),
    ( 4, 104, 3, 1,  300.00, 'confirmed'),
    ( 5, 102, 3, 1,  800.00, 'cancelled'),
    ( 6, 101, 5, 3, 1500.00, 'confirmed'),
    ( 7, 104, 4, 2,  600.00, 'confirmed'),
    ( 8, 102, 1, 1,  800.00, 'confirmed'),
    ( 9, 104, 5, 1,  350.00, 'confirmed'),
    (10, 106, 4, 2,  500.00, 'cancelled'),
    (11, 104, 3, 2,  700.00, 'confirmed'),
    (12, 101, 4, 2, 1000.00, 'cancelled'),
    (13, 107, 3, 2, 1200.00, 'confirmed'),
    (14, 107, 5, 2, 1200.00, 'confirmed'),
    (15, 107, 1, 1,  600.00, 'confirmed');

-- Explicit IDs do not advance the identity sequences, so move each sequence
-- past the seeded maximum. The next generated id will be max + 1.
SELECT setval(pg_get_serial_sequence('users',    'id'), (SELECT MAX(id) FROM users));
SELECT setval(pg_get_serial_sequence('events',   'id'), (SELECT MAX(id) FROM events));
SELECT setval(pg_get_serial_sequence('bookings', 'id'), (SELECT MAX(id) FROM bookings));

COMMIT;
