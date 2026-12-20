-- ============================================================================
-- EventHive — validation tests (test.sql)
-- ----------------------------------------------------------------------------
-- Run AFTER schema.sql and seed.sql:
--     psql -U postgres -d eventhive_db -v ON_ERROR_STOP=1 -f test.sql
--
-- The expected values below come from the official QUERY.md sample dataset
-- and expected query results.
--
-- How it works
--   * Every test runs inside ONE transaction that ends with ROLLBACK, so the
--     seeded data is left exactly as it was (no test rows survive). Identity
--     sequences are not transactional, so they are reset to the seeded
--     maximum right after the ROLLBACK.
--   * Tests that expect the database to reject something catch the error in a
--     PL/pgSQL sub-block and record a PASS. If the statement unexpectedly
--     succeeds, the test records a FAIL.
--   * Results are printed as a table at the end. If any test FAILED, the
--     script raises an error so the failure is impossible to miss.
-- ============================================================================

BEGIN;

CREATE TEMP TABLE test_results (
    test_no   SERIAL PRIMARY KEY,
    test_name TEXT   NOT NULL,
    status    TEXT   NOT NULL CHECK (status IN ('PASS', 'FAIL')),
    detail    TEXT
) ON COMMIT DROP;

-- Small helper so every test records a row the same way.
CREATE FUNCTION pg_temp.record_test(p_name TEXT, p_passed BOOLEAN, p_detail TEXT DEFAULT NULL)
RETURNS VOID
LANGUAGE plpgsql
AS $$
BEGIN
    INSERT INTO pg_temp.test_results (test_name, status, detail)
    VALUES (
        p_name,
        CASE WHEN p_passed IS TRUE THEN 'PASS' ELSE 'FAIL' END,
        p_detail
    );
END;
$$;

-- ============================================================================
-- 1. Official seed integrity (QUERY.md dataset)
-- ============================================================================
DO $$
DECLARE
    v_bad    INTEGER;
    v_actual TEXT;
BEGIN
    PERFORM pg_temp.record_test(
        'Seed: 5 users, 7 events and 15 bookings are present',
        (SELECT COUNT(*) FROM users) = 5
        AND (SELECT COUNT(*) FROM events) = 7
        AND (SELECT COUNT(*) FROM bookings) = 15,
        format('users=%s, events=%s, bookings=%s',
               (SELECT COUNT(*) FROM users),
               (SELECT COUNT(*) FROM events),
               (SELECT COUNT(*) FROM bookings))
    );

    SELECT string_agg(format('%s|%s|%s|%s', id, name, email, role), '; ' ORDER BY id)
      INTO v_actual
      FROM users;

    PERFORM pg_temp.record_test(
        'Seed: users match QUERY.md (names, emails, roles)',
        v_actual IS NOT DISTINCT FROM '1|Farah Ahmed|farah@example.com|organizer; 2|Sami Khan|sami@example.com|organizer; 3|Nadia Islam|nadia@example.com|attendee; 4|Arif Rahman|arif@example.com|attendee; 5|Jui Roy|jui@example.com|attendee',
        COALESCE(v_actual, '<no rows>')
    );

    SELECT string_agg(format('%s|%s|%s|%s|%s|%s|%s|%s|%s',
                             id, title, category,
                             to_char(date AT TIME ZONE 'Asia/Dhaka', 'YYYY-MM-DD HH24:MI'),
                             location, total_seats, available_seats, price, organizer_id),
                      '; ' ORDER BY id)
      INTO v_actual
      FROM events;

    PERFORM pg_temp.record_test(
        'Seed: events match QUERY.md (title, category, date, location, seats, price, organizer)',
        v_actual IS NOT DISTINCT FROM '101|SQL Bootcamp|tech|2027-02-12 10:00|Dhaka|12|6|500.00|1; 102|Acoustic Night|music|2027-02-08 18:00|Dhaka|10|5|800.00|2; 103|Git Workshop|tech|2027-02-01 09:00|Online|20|20|0.00|1; 104|SQL Bootcamp|tech|2027-02-20 10:00|Chattogram|6|0|350.00|2; 105|Design Lab|workshop|2027-02-18 15:00|Khulna|25|25|350.00|1; 106|Cloud Basics|tech|2027-01-31 14:00|Online|15|15|250.00|2; 107|Photo Walk|workshop|2027-02-14 08:00|Sylhet|10|5|600.00|2',
        COALESCE(v_actual, '<no rows>')
    );

    SELECT string_agg(format('%s|%s|%s|%s|%s|%s',
                             id, event_id, attendee_id, tickets_booked, total_price, status),
                      '; ' ORDER BY id)
      INTO v_actual
      FROM bookings;

    PERFORM pg_temp.record_test(
        'Seed: all 15 bookings match QUERY.md (event, attendee, tickets, total_price, status)',
        v_actual IS NOT DISTINCT FROM '1|101|3|2|1000.00|confirmed; 2|102|4|4|3200.00|confirmed; 3|101|2|1|500.00|confirmed; 4|104|3|1|300.00|confirmed; 5|102|3|1|800.00|cancelled; 6|101|5|3|1500.00|confirmed; 7|104|4|2|600.00|confirmed; 8|102|1|1|800.00|confirmed; 9|104|5|1|350.00|confirmed; 10|106|4|2|500.00|cancelled; 11|104|3|2|700.00|confirmed; 12|101|4|2|1000.00|cancelled; 13|107|3|2|1200.00|confirmed; 14|107|5|2|1200.00|confirmed; 15|107|1|1|600.00|confirmed',
        COALESCE(v_actual, '<no rows>')
    );

    PERFORM pg_temp.record_test(
        'Seed: 12 confirmed and 3 cancelled bookings with official totals (11950.00 and 2300.00)',
        (SELECT COUNT(*) FROM bookings WHERE status = 'confirmed') = 12
        AND (SELECT COUNT(*) FROM bookings WHERE status = 'cancelled') = 3
        AND (SELECT SUM(total_price) FROM bookings WHERE status = 'confirmed') = 11950.00
        AND (SELECT SUM(total_price) FROM bookings WHERE status = 'cancelled') = 2300.00,
        format('confirmed=%s (total %s), cancelled=%s (total %s)',
               (SELECT COUNT(*) FROM bookings WHERE status = 'confirmed'),
               (SELECT SUM(total_price) FROM bookings WHERE status = 'confirmed'),
               (SELECT COUNT(*) FROM bookings WHERE status = 'cancelled'),
               (SELECT SUM(total_price) FROM bookings WHERE status = 'cancelled'))
    );

    -- Seat invariant: total_seats - available_seats = confirmed tickets only.
    SELECT COUNT(*) INTO v_bad
    FROM events AS e
    WHERE e.available_seats <> e.total_seats - COALESCE((
        SELECT SUM(b.tickets_booked)
        FROM bookings AS b
        WHERE b.event_id = e.id
          AND b.status = 'confirmed'
    ), 0);

    PERFORM pg_temp.record_test(
        'Seed: available_seats = total_seats - confirmed tickets for every event',
        v_bad = 0,
        format('%s inconsistent event(s)', v_bad)
    );

    SELECT string_agg(format('%s:%s', id, available_seats), ', ' ORDER BY id)
      INTO v_actual
      FROM events;

    PERFORM pg_temp.record_test(
        'Seed: official available seats (101:6, 102:5, 103:20, 104:0, 105:25, 106:15, 107:5)',
        v_actual IS NOT DISTINCT FROM '101:6, 102:5, 103:20, 104:0, 105:25, 106:15, 107:5',
        COALESCE(v_actual, '<no rows>')
    );

    -- Event 106 has a cancelled booking (10) and no confirmed bookings, so
    -- cancelled tickets must not have consumed any seats.
    PERFORM pg_temp.record_test(
        'Seed: cancelled bookings do not consume seats (event 106: 2 cancelled tickets, still 15 of 15 available)',
        (SELECT available_seats FROM events WHERE id = 106) = 15
        AND (SELECT total_seats FROM events WHERE id = 106) = 15
        AND EXISTS (
            SELECT 1 FROM bookings
            WHERE event_id = 106 AND status = 'cancelled' AND tickets_booked = 2
        ),
        format('event 106: available=%s, total=%s, cancelled tickets=2',
               (SELECT available_seats FROM events WHERE id = 106),
               (SELECT total_seats FROM events WHERE id = 106))
    );

    SELECT COUNT(*) INTO v_bad
    FROM bookings AS b
    JOIN events AS e ON e.id = b.event_id
    WHERE b.attendee_id = e.organizer_id;

    PERFORM pg_temp.record_test(
        'Seed: no organizer booked their own event',
        v_bad = 0,
        format('%s violation(s)', v_bad)
    );

    -- Event 104 changed its price from 300.00 to 350.00 after booking 7, so
    -- bookings 4 and 7 (ids <= 7) were priced at 300.00; later bookings at 350.00.
    SELECT COUNT(*) INTO v_bad
    FROM bookings AS b
    JOIN events AS e ON e.id = b.event_id
    WHERE b.total_price <> ROUND(
        b.tickets_booked * CASE
            WHEN b.event_id = 104 AND b.id <= 7 THEN 300.00
            ELSE e.price
        END, 2);

    PERFORM pg_temp.record_test(
        'Seed: every booking total_price equals tickets x the price in effect at booking time (incl. Event 104 history)',
        v_bad = 0,
        format('%s inconsistent booking(s)', v_bad)
    );

    PERFORM pg_temp.record_test(
        'Seed: Event 104 historical prices preserved (bookings 4,7 = 300.00, 600.00 at old price 300; bookings 9,11 = 350.00, 700.00 at current price 350)',
        (SELECT total_price FROM bookings WHERE id = 4)  = 300.00
        AND (SELECT total_price FROM bookings WHERE id = 7)  = 600.00
        AND (SELECT total_price FROM bookings WHERE id = 9)  = 350.00
        AND (SELECT total_price FROM bookings WHERE id = 11) = 700.00
        AND (SELECT price FROM events WHERE id = 104) = 350.00,
        format('b4=%s, b7=%s, b9=%s, b11=%s, event price=%s',
               (SELECT total_price FROM bookings WHERE id = 4),
               (SELECT total_price FROM bookings WHERE id = 7),
               (SELECT total_price FROM bookings WHERE id = 9),
               (SELECT total_price FROM bookings WHERE id = 11),
               (SELECT price FROM events WHERE id = 104))
    );

    PERFORM pg_temp.record_test(
        'Seed: Event 104 confirmed revenue is 1950.00 (300 + 600 + 350 + 700)',
        (SELECT SUM(total_price) FROM bookings WHERE event_id = 104 AND status = 'confirmed') = 1950.00,
        format('revenue=%s',
               (SELECT SUM(total_price) FROM bookings WHERE event_id = 104 AND status = 'confirmed'))
    );

    SELECT COUNT(*) INTO v_bad
    FROM users AS u
    WHERE u.password !~ '^\$2[aby]\$\d{2}\$[./A-Za-z0-9]{53}$';

    PERFORM pg_temp.record_test(
        'Seed: every password is stored as a bcrypt hash (not plaintext)',
        v_bad = 0,
        format('%s user(s) without a bcrypt hash', v_bad)
    );
END;
$$;

-- ============================================================================
-- 2. Assignment query results vs official expected output (QUERY.md)
-- ============================================================================
DO $$
DECLARE
    v_actual      TEXT;
    v_rows        INTEGER;
    v_cancelled   INTEGER;
    v_first_row   TEXT;
    v_last_row    TEXT;
BEGIN
    -- Query 1 --------------------------------------------------------------
    SELECT COUNT(*),
           COUNT(*) FILTER (WHERE b.status = 'cancelled')
      INTO v_rows, v_cancelled
      FROM bookings AS b
      INNER JOIN users  AS u ON u.id = b.attendee_id
      INNER JOIN events AS e ON e.id = b.event_id;

    PERFORM pg_temp.record_test(
        'Query 1: returns all 15 bookings, including the 3 cancelled ones',
        v_rows = 15 AND v_cancelled = 3,
        format('rows=%s, cancelled=%s', v_rows, v_cancelled)
    );

    SELECT format('%s|%s|%s|%s|%s|%s|%s',
                  b.id, u.name, e.id, e.title, b.tickets_booked, b.total_price, b.status)
      INTO v_first_row
      FROM bookings AS b
      INNER JOIN users  AS u ON u.id = b.attendee_id
      INNER JOIN events AS e ON e.id = b.event_id
     ORDER BY b.id ASC
     LIMIT 1;

    SELECT format('%s|%s|%s|%s|%s|%s|%s',
                  b.id, u.name, e.id, e.title, b.tickets_booked, b.total_price, b.status)
      INTO v_last_row
      FROM bookings AS b
      INNER JOIN users  AS u ON u.id = b.attendee_id
      INNER JOIN events AS e ON e.id = b.event_id
     ORDER BY b.id ASC
     OFFSET 14 ROWS FETCH FIRST 1 ROW ONLY;

    PERFORM pg_temp.record_test(
        'Query 1: ordered by booking_id ascending, first row is booking 1',
        v_first_row IS NOT DISTINCT FROM '1|Nadia Islam|101|SQL Bootcamp|2|1000.00|confirmed',
        COALESCE(v_first_row, '<no rows>')
    );

    PERFORM pg_temp.record_test(
        'Query 1: last row is booking 15 (Farah Ahmed, Photo Walk)',
        v_last_row IS NOT DISTINCT FROM '15|Farah Ahmed|107|Photo Walk|1|600.00|confirmed',
        COALESCE(v_last_row, '<no rows>')
    );

    SELECT string_agg(format('%s|%s|%s|%s|%s|%s|%s',
                             b.id, u.name, e.id, e.title, b.tickets_booked, b.total_price, b.status),
                      '; ' ORDER BY b.id)
      INTO v_actual
      FROM bookings AS b
      INNER JOIN users  AS u ON u.id = b.attendee_id
      INNER JOIN events AS e ON e.id = b.event_id
     WHERE b.status = 'cancelled';

    PERFORM pg_temp.record_test(
        'Query 1: cancelled bookings 5, 10 and 12 are included with their details',
        v_actual IS NOT DISTINCT FROM '5|Nadia Islam|102|Acoustic Night|1|800.00|cancelled; 10|Arif Rahman|106|Cloud Basics|2|500.00|cancelled; 12|Arif Rahman|101|SQL Bootcamp|2|1000.00|cancelled',
        COALESCE(v_actual, '<no rows>')
    );

    -- Query 2 --------------------------------------------------------------
    WITH q AS (
        SELECT e.id AS event_id, e.title, e.category
        FROM events AS e
        WHERE NOT EXISTS (
            SELECT 1 FROM bookings AS b WHERE b.event_id = e.id
        )
    )
    SELECT string_agg(format('%s|%s|%s', event_id, title, category), '; ' ORDER BY event_id)
      INTO v_actual
      FROM q;

    PERFORM pg_temp.record_test(
        'Query 2: returns only events with no booking history',
        v_actual IS NOT DISTINCT FROM '103|Git Workshop|tech; 105|Design Lab|workshop',
        COALESCE(v_actual, '<no rows>')
    );

    -- Event 106 has only cancelled booking 10: it HAS booking history, so
    -- NOT EXISTS must not return it even though all 15 seats are available.
    PERFORM pg_temp.record_test(
        'Query 2: event 106 (only cancelled booking 10) has booking history and is excluded',
        EXISTS (SELECT 1 FROM bookings WHERE event_id = 106 AND status = 'cancelled')
        AND NOT EXISTS (SELECT 1 FROM bookings WHERE event_id = 106 AND status = 'confirmed')
        AND NOT EXISTS (
            SELECT 1
            FROM events AS e
            WHERE e.id = 106
              AND NOT EXISTS (SELECT 1 FROM bookings AS b WHERE b.event_id = e.id)
        ),
        'event 106 has only cancelled booking 10; NOT EXISTS treats it as having booking history'
    );

    -- Query 3 --------------------------------------------------------------
    WITH q AS (
        SELECT e.id AS event_id, e.title, e.available_seats, e.price, e.date
        FROM events AS e
        WHERE e.category = 'tech'
          AND e.available_seats > 0
          AND e.date >= TIMESTAMPTZ '2027-02-01 09:00:00+06'
    )
    SELECT string_agg(format('%s|%s|%s|%s', event_id, title, available_seats, price),
                      '; ' ORDER BY date, event_id)
      INTO v_actual
      FROM q;

    PERFORM pg_temp.record_test(
        'Query 3: available tech events from the cutoff date, ordered by date then id',
        v_actual IS NOT DISTINCT FROM '103|Git Workshop|20|0.00; 101|SQL Bootcamp|6|500.00',
        COALESCE(v_actual, '<no rows>')
    );

    -- Event 103 starts exactly at the cutoff: the >= comparison must include it.
    PERFORM pg_temp.record_test(
        'Query 3: event 103 starts exactly at the cutoff 2027-02-01 09:00:00+06 and is included',
        (SELECT date FROM events WHERE id = 103) = TIMESTAMPTZ '2027-02-01 09:00:00+06'
        AND (SELECT string_agg(q.event_id::text, ',' ORDER BY q.date, q.event_id)
             FROM (
                 SELECT e.id AS event_id, e.date
                 FROM events AS e
                 WHERE e.category = 'tech'
                   AND e.available_seats > 0
                   AND e.date >= TIMESTAMPTZ '2027-02-01 09:00:00+06'
             ) AS q) = '103,101',
        format('event 103 date=%s; Query 3 ids=%s',
               (SELECT date FROM events WHERE id = 103),
               (SELECT string_agg(q.event_id::text, ',' ORDER BY q.date, q.event_id)
                FROM (
                    SELECT e.id AS event_id, e.date
                    FROM events AS e
                    WHERE e.category = 'tech'
                      AND e.available_seats > 0
                      AND e.date >= TIMESTAMPTZ '2027-02-01 09:00:00+06'
                ) AS q))
    );

    -- Query 4 --------------------------------------------------------------
    WITH q AS (
        SELECT e.id AS event_id,
               e.title,
               COUNT(*) AS confirmed_bookings,
               SUM(b.tickets_booked) AS tickets_sold,
               SUM(b.total_price) AS revenue
        FROM events AS e
        INNER JOIN bookings AS b ON b.event_id = e.id
        WHERE b.status = 'confirmed'
        GROUP BY e.id, e.title
        HAVING COUNT(*) > 2
    )
    SELECT string_agg(format('%s|%s|%s|%s|%s', event_id, title, confirmed_bookings, tickets_sold, revenue),
                      '; ' ORDER BY revenue DESC, event_id ASC)
      INTO v_actual
      FROM q;

    PERFORM pg_temp.record_test(
        'Query 4: confirmed-only sales and revenue for events with more than 2 confirmed bookings',
        v_actual IS NOT DISTINCT FROM '101|SQL Bootcamp|3|6|3000.00; 107|Photo Walk|3|5|3000.00; 104|SQL Bootcamp|4|6|1950.00',
        COALESCE(v_actual, '<no rows>')
    );

    PERFORM pg_temp.record_test(
        'Revenue rule: cancelled bookings are excluded (event 101: 3000.00 vs 4000.00; event 106: 0.00 vs 500.00)',
        (SELECT SUM(total_price) FROM bookings WHERE event_id = 101 AND status = 'confirmed') = 3000.00
        AND (SELECT SUM(total_price) FROM bookings WHERE event_id = 101) = 4000.00
        AND (SELECT COALESCE(SUM(total_price), 0) FROM bookings WHERE event_id = 106 AND status = 'confirmed') = 0.00
        AND (SELECT SUM(total_price) FROM bookings WHERE event_id = 106) = 500.00,
        format('event 101 confirmed=%s, all=%s; event 106 confirmed=%s, all=%s',
               (SELECT SUM(total_price) FROM bookings WHERE event_id = 101 AND status = 'confirmed'),
               (SELECT SUM(total_price) FROM bookings WHERE event_id = 101),
               (SELECT COALESCE(SUM(total_price), 0) FROM bookings WHERE event_id = 106 AND status = 'confirmed'),
               (SELECT SUM(total_price) FROM bookings WHERE event_id = 106))
    );
END;
$$;

-- ============================================================================
-- 3. Booking lifecycle: create, cancel, cancel again, reactivate, delete
-- ============================================================================
DO $$
DECLARE
    v_event_id     INTEGER := 101;   -- 12 seats, 6 booked in seed => 6 available
    v_attendee_id  INTEGER := 5;     -- Jui Roy (attendee); repeats her booking 6 on event 101
    v_seats_before INTEGER;
    v_seats_after  INTEGER;
    v_booking      bookings%ROWTYPE;
    v_cancelled    bookings%ROWTYPE;
    v_error        TEXT;
BEGIN
    SELECT available_seats INTO v_seats_before FROM events WHERE id = v_event_id;

    -- Normal booking: 2 tickets for a 500.00 event. Jui already booked this
    -- event (booking 6), which also proves repeat bookings are allowed.
    INSERT INTO bookings (event_id, attendee_id, tickets_booked)
    VALUES (v_event_id, v_attendee_id, 2)
    RETURNING * INTO v_booking;

    SELECT available_seats INTO v_seats_after FROM events WHERE id = v_event_id;

    PERFORM pg_temp.record_test(
        'Normal booking: seats decrease by tickets booked',
        v_seats_after = v_seats_before - 2,
        format('available_seats %s -> %s (booked 2)', v_seats_before, v_seats_after)
    );

    PERFORM pg_temp.record_test(
        'Normal booking: status defaults to confirmed and total_price is computed by trigger',
        v_booking.status = 'confirmed' AND v_booking.total_price = 1000.00,
        format('booking_id=%s, status=%s, total_price=%s (expected 1000.00 = 2 x 500.00)',
               v_booking.id, v_booking.status, v_booking.total_price)
    );

    -- Cancellation
    UPDATE bookings SET status = 'cancelled' WHERE id = v_booking.id;
    SELECT available_seats INTO v_seats_after FROM events WHERE id = v_event_id;

    PERFORM pg_temp.record_test(
        'Cancellation: seats are restored',
        v_seats_after = v_seats_before,
        format('available_seats %s -> %s after cancel', v_seats_before, v_seats_after)
    );

    -- Repeated cancellation must be a harmless no-op
    UPDATE bookings SET status = 'cancelled' WHERE id = v_booking.id;
    SELECT available_seats INTO v_seats_after FROM events WHERE id = v_event_id;

    PERFORM pg_temp.record_test(
        'Repeated cancellation: seats are restored exactly once',
        v_seats_after = v_seats_before,
        format('available_seats=%s after second cancel (expected %s)', v_seats_after, v_seats_before)
    );

    SELECT * INTO v_cancelled FROM bookings WHERE id = v_booking.id;

    PERFORM pg_temp.record_test(
        'Cancellation: booking stays in history with its original price',
        v_cancelled.id IS NOT NULL
        AND v_cancelled.status = 'cancelled'
        AND v_cancelled.total_price = 1000.00,
        format('booking_id=%s still exists, status=%s, total_price=%s',
               v_cancelled.id, v_cancelled.status, v_cancelled.total_price)
    );

    -- Reactivating a cancelled booking must be rejected
    v_error := NULL;
    BEGIN
        UPDATE bookings SET status = 'confirmed' WHERE id = v_booking.id;
    EXCEPTION WHEN check_violation THEN
        v_error := SQLERRM;
    END;

    PERFORM pg_temp.record_test(
        'Cancelled booking cannot be confirmed again',
        v_error IS NOT NULL,
        COALESCE(v_error, 'UPDATE unexpectedly succeeded')
    );

    -- Deleting the cancelled booking must not move seats
    DELETE FROM bookings WHERE id = v_booking.id;
    SELECT available_seats INTO v_seats_after FROM events WHERE id = v_event_id;

    PERFORM pg_temp.record_test(
        'Delete: deleting a cancelled booking does not restore seats again',
        v_seats_after = v_seats_before,
        format('available_seats=%s after deleting cancelled booking (expected %s)',
               v_seats_after, v_seats_before)
    );
END;
$$;

-- ============================================================================
-- 4. Insufficient seats, exact-capacity boundary and cancelled inserts
-- ============================================================================
DO $$
DECLARE
    v_error        TEXT;
    v_seats_before INTEGER;
    v_seats_after  INTEGER;
    v_booking_id   INTEGER;
    v_booking      bookings%ROWTYPE;
BEGIN
    -- Event 104 is sold out in the seed (6 of 6 seats booked)
    SELECT available_seats INTO v_seats_before FROM events WHERE id = 104;

    BEGIN
        INSERT INTO bookings (event_id, attendee_id, tickets_booked)
        VALUES (104, 5, 1);
    EXCEPTION WHEN check_violation THEN
        v_error := SQLERRM;
    END;

    SELECT available_seats INTO v_seats_after FROM events WHERE id = 104;

    PERFORM pg_temp.record_test(
        'Insufficient seats: booking on a sold-out event is rejected',
        v_error IS NOT NULL,
        COALESCE(v_error, 'INSERT unexpectedly succeeded')
    );

    PERFORM pg_temp.record_test(
        'Insufficient seats: available_seats is unchanged after rejection',
        v_seats_after = v_seats_before,
        format('available_seats before=%s, after=%s', v_seats_before, v_seats_after)
    );

    -- Event 101 has 6 seats left; asking for 7 must fail
    v_error := NULL;
    SELECT available_seats INTO v_seats_before FROM events WHERE id = 101;

    BEGIN
        INSERT INTO bookings (event_id, attendee_id, tickets_booked)
        VALUES (101, 4, v_seats_before + 1);
    EXCEPTION WHEN check_violation THEN
        v_error := SQLERRM;
    END;

    PERFORM pg_temp.record_test(
        'Insufficient seats: requesting more than available is rejected',
        v_error IS NOT NULL,
        COALESCE(v_error, 'INSERT unexpectedly succeeded')
    );

    -- Boundary: asking for exactly the remaining seats must succeed
    INSERT INTO bookings (event_id, attendee_id, tickets_booked)
    VALUES (101, 4, v_seats_before)
    RETURNING id INTO v_booking_id;

    SELECT available_seats INTO v_seats_after FROM events WHERE id = 101;

    PERFORM pg_temp.record_test(
        'Boundary: booking exactly the remaining seats is allowed and leaves 0',
        v_seats_after = 0,
        format('requested=%s, available_seats after=%s', v_seats_before, v_seats_after)
    );

    DELETE FROM bookings WHERE id = v_booking_id;
    SELECT available_seats INTO v_seats_after FROM events WHERE id = 101;

    PERFORM pg_temp.record_test(
        'Delete: deleting a confirmed booking releases its seats',
        v_seats_after = v_seats_before,
        format('available_seats %s -> %s after delete', v_seats_before, v_seats_after)
    );

    -- A booking inserted directly as 'cancelled' is history: it reserves no seats
    SELECT available_seats INTO v_seats_before FROM events WHERE id = 105;

    INSERT INTO bookings (event_id, attendee_id, tickets_booked, status)
    VALUES (105, 3, 4, 'cancelled')
    RETURNING * INTO v_booking;

    SELECT available_seats INTO v_seats_after FROM events WHERE id = 105;

    PERFORM pg_temp.record_test(
        'Insert cancelled booking: no seats are reserved',
        v_seats_after = v_seats_before,
        format('available_seats before=%s, after=%s (inserted 4 cancelled tickets)',
               v_seats_before, v_seats_after)
    );

    PERFORM pg_temp.record_test(
        'Insert cancelled booking: total_price is still computed from the current price',
        v_booking.total_price = 1400.00,
        format('total_price=%s (expected 1400.00 = 4 x 350.00)', v_booking.total_price)
    );

    DELETE FROM bookings WHERE id = v_booking.id;
    SELECT available_seats INTO v_seats_after FROM events WHERE id = 105;

    PERFORM pg_temp.record_test(
        'Delete: deleting a cancelled booking leaves seats unchanged',
        v_seats_after = v_seats_before,
        format('available_seats=%s (expected %s)', v_seats_after, v_seats_before)
    );
END;
$$;

-- ============================================================================
-- 5. Price snapshot, price integrity and controlled historical import
-- ============================================================================
DO $$
DECLARE
    v_old_total    NUMERIC;
    v_new_booking  bookings%ROWTYPE;
    v_seats_before INTEGER;
    v_seats_after  INTEGER;
BEGIN
    -- Booking 1: event 101, 2 tickets x 500.00 = 1000.00
    SELECT total_price INTO v_old_total FROM bookings WHERE id = 1;

    UPDATE events SET price = 750.00 WHERE id = 101;

    PERFORM pg_temp.record_test(
        'Price change: existing booking keeps its original total_price',
        (SELECT total_price FROM bookings WHERE id = 1) = v_old_total
        AND v_old_total = 1000.00,
        format('before=%s, after event price changed to 750.00=%s',
               v_old_total, (SELECT total_price FROM bookings WHERE id = 1))
    );

    SELECT available_seats INTO v_seats_before FROM events WHERE id = 101;

    INSERT INTO bookings (event_id, attendee_id, tickets_booked)
    VALUES (101, 4, 1)
    RETURNING * INTO v_new_booking;

    PERFORM pg_temp.record_test(
        'Price change: a new booking uses the new event price',
        v_new_booking.total_price = 750.00,
        format('total_price=%s (expected 750.00)', v_new_booking.total_price)
    );

    DELETE FROM bookings WHERE id = v_new_booking.id;
    SELECT available_seats INTO v_seats_after FROM events WHERE id = 101;

    PERFORM pg_temp.record_test(
        'Delete: seats restored after cleaning up the price-change test booking',
        v_seats_after = v_seats_before,
        format('available_seats %s -> %s', v_seats_before, v_seats_after)
    );

    -- Restore the original event price
    UPDATE events SET price = 500.00 WHERE id = 101;

    -- Normal mode: a caller-supplied total_price is ignored (price integrity)
    SELECT available_seats INTO v_seats_before FROM events WHERE id = 101;

    INSERT INTO bookings (event_id, attendee_id, tickets_booked, total_price)
    VALUES (101, 4, 1, 1.00)
    RETURNING * INTO v_new_booking;

    SELECT available_seats INTO v_seats_after FROM events WHERE id = 101;

    PERFORM pg_temp.record_test(
        'Price integrity: normal callers cannot set total_price (supplied 1.00, computed 500.00)',
        v_new_booking.total_price = 500.00 AND v_seats_after = v_seats_before - 1,
        format('total_price=%s (expected 500.00), available_seats %s -> %s',
               v_new_booking.total_price, v_seats_before, v_seats_after)
    );

    DELETE FROM bookings WHERE id = v_new_booking.id;
    SELECT available_seats INTO v_seats_after FROM events WHERE id = 101;

    PERFORM pg_temp.record_test(
        'Price integrity: seats restored after the normal-mode test booking is deleted',
        v_seats_after = v_seats_before,
        format('available_seats %s -> %s', v_seats_before, v_seats_after)
    );

    -- Controlled historical import mode (table owner + transaction-local setting)
    PERFORM set_config('eventhive.import_mode', 'on', true);

    INSERT INTO bookings (event_id, attendee_id, tickets_booked, total_price)
    VALUES (101, 4, 1, 450.00)
    RETURNING * INTO v_new_booking;

    SELECT available_seats INTO v_seats_after FROM events WHERE id = 101;

    PERFORM pg_temp.record_test(
        'Historical import mode: an explicit total_price supplied by the owner is preserved (450.00)',
        v_new_booking.total_price = 450.00 AND v_seats_after = v_seats_before - 1,
        format('total_price=%s (expected 450.00), available_seats %s -> %s',
               v_new_booking.total_price, v_seats_before, v_seats_after)
    );

    PERFORM set_config('eventhive.import_mode', 'off', true);

    DELETE FROM bookings WHERE id = v_new_booking.id;
    SELECT available_seats INTO v_seats_after FROM events WHERE id = 101;

    PERFORM pg_temp.record_test(
        'Historical import mode: a confirmed imported booking still reserves seats (restored on delete)',
        v_seats_after = v_seats_before,
        format('available_seats %s -> %s', v_seats_before, v_seats_after)
    );
END;
$$;

-- ============================================================================
-- 6. Organizer booking restrictions
-- ============================================================================
DO $$
DECLARE
    v_error        TEXT;
    v_booking_id   INTEGER;
    v_seats_before INTEGER;
    v_seats_after  INTEGER;
BEGIN
    -- Farah Ahmed (user 1) organizes event 101 -> must be rejected
    BEGIN
        INSERT INTO bookings (event_id, attendee_id, tickets_booked)
        VALUES (101, 1, 1);
    EXCEPTION WHEN check_violation THEN
        v_error := SQLERRM;
    END;

    PERFORM pg_temp.record_test(
        'Organizer cannot book their own event',
        v_error IS NOT NULL,
        COALESCE(v_error, 'INSERT unexpectedly succeeded')
    );

    -- Sami Khan (user 2) organizes events 102, 104, 106 and 107, NOT 105
    -- (Farah's event) -> booking is allowed.
    v_error := NULL;
    SELECT available_seats INTO v_seats_before FROM events WHERE id = 105;

    BEGIN
        INSERT INTO bookings (event_id, attendee_id, tickets_booked)
        VALUES (105, 2, 1)
        RETURNING id INTO v_booking_id;
    EXCEPTION WHEN check_violation THEN
        v_error := SQLERRM;
    END;

    SELECT available_seats INTO v_seats_after FROM events WHERE id = 105;

    PERFORM pg_temp.record_test(
        'Organizer can book another organizer''s event',
        v_error IS NULL
        AND v_booking_id IS NOT NULL
        AND v_seats_after = v_seats_before - 1,
        COALESCE(v_error, format('booking_id=%s, available_seats %s -> %s',
                                 v_booking_id, v_seats_before, v_seats_after))
    );

    IF v_booking_id IS NOT NULL THEN
        DELETE FROM bookings WHERE id = v_booking_id;
    END IF;

    -- Official seed case: booking 8 is Farah (organizer of 101, 103, 105)
    -- booking Sami's event 102 (organizer 2).
    PERFORM pg_temp.record_test(
        'Seed: organizer Farah booked another organizer''s event (booking 8 -> event 102)',
        EXISTS (
            SELECT 1
            FROM bookings AS b
            JOIN events AS e ON e.id = b.event_id
            JOIN users  AS u ON u.id = b.attendee_id
            WHERE b.id = 8
              AND b.event_id = 102
              AND u.role = 'organizer'
              AND e.organizer_id <> b.attendee_id
        ),
        'booking 8: Farah Ahmed (organizer) -> event 102 organized by Sami Khan'
    );
END;
$$;

-- ============================================================================
-- 7. Protections against invalid booking and event changes
-- ============================================================================
DO $$
DECLARE
    v_error        TEXT;
    v_new_event_id INTEGER;
    v_ts_before    TIMESTAMPTZ;
    v_ts_after     TIMESTAMPTZ;
    v_new_user_id  INTEGER;
    v_seats_before INTEGER;
    v_seats_after  INTEGER;
BEGIN
    -- --- Booking fields are immutable after creation ------------------------
    BEGIN
        UPDATE bookings SET tickets_booked = 5 WHERE id = 1;
    EXCEPTION WHEN check_violation THEN v_error := SQLERRM; END;
    PERFORM pg_temp.record_test(
        'Booking update: tickets_booked cannot be changed',
        v_error IS NOT NULL, COALESCE(v_error, 'UPDATE unexpectedly succeeded')
    );

    v_error := NULL;
    BEGIN
        UPDATE bookings SET event_id = 104 WHERE id = 1;
    EXCEPTION WHEN check_violation THEN v_error := SQLERRM; END;
    PERFORM pg_temp.record_test(
        'Booking update: event_id cannot be changed',
        v_error IS NOT NULL, COALESCE(v_error, 'UPDATE unexpectedly succeeded')
    );

    v_error := NULL;
    BEGIN
        UPDATE bookings SET attendee_id = 4 WHERE id = 1;
    EXCEPTION WHEN check_violation THEN v_error := SQLERRM; END;
    PERFORM pg_temp.record_test(
        'Booking update: attendee_id cannot be changed',
        v_error IS NOT NULL, COALESCE(v_error, 'UPDATE unexpectedly succeeded')
    );

    v_error := NULL;
    BEGIN
        UPDATE bookings SET total_price = 1.00 WHERE id = 1;
    EXCEPTION WHEN check_violation THEN v_error := SQLERRM; END;
    PERFORM pg_temp.record_test(
        'Booking update: total_price cannot be rewritten',
        v_error IS NOT NULL, COALESCE(v_error, 'UPDATE unexpectedly succeeded')
    );

    v_error := NULL;
    BEGIN
        UPDATE bookings SET created_at = TIMESTAMPTZ '2000-01-01 00:00:00+06' WHERE id = 1;
    EXCEPTION WHEN check_violation THEN v_error := SQLERRM; END;
    PERFORM pg_temp.record_test(
        'Booking update: created_at cannot be rewritten',
        v_error IS NOT NULL, COALESCE(v_error, 'UPDATE unexpectedly succeeded')
    );

    -- --- available_seats cannot be edited directly --------------------------
    v_error := NULL;
    BEGIN
        UPDATE events SET available_seats = 100 WHERE id = 101;
    EXCEPTION WHEN check_violation THEN v_error := SQLERRM; END;
    PERFORM pg_temp.record_test(
        'Events: available_seats cannot be edited directly',
        v_error IS NOT NULL, COALESCE(v_error, 'UPDATE unexpectedly succeeded')
    );

    v_error := NULL;
    BEGIN
        UPDATE events SET available_seats = 0 WHERE id = 101;
    EXCEPTION WHEN check_violation THEN v_error := SQLERRM; END;
    PERFORM pg_temp.record_test(
        'Events: available_seats cannot be zeroed directly',
        v_error IS NOT NULL, COALESCE(v_error, 'UPDATE unexpectedly succeeded')
    );

    -- --- Events: organizer role and capacity rules --------------------------
    v_error := NULL;
    BEGIN
        UPDATE events SET organizer_id = 3 WHERE id = 101;  -- user 3 is an attendee
    EXCEPTION WHEN check_violation THEN v_error := SQLERRM; END;
    PERFORM pg_temp.record_test(
        'Events: organizer_id must reference a user with role organizer',
        v_error IS NOT NULL, COALESCE(v_error, 'UPDATE unexpectedly succeeded')
    );

    -- User 1 (Farah) IS an organizer, but holds confirmed booking 8 on event
    -- 102, so she cannot become the organizer of that event.
    v_error := NULL;
    BEGIN
        UPDATE events SET organizer_id = 1 WHERE id = 102;
    EXCEPTION WHEN check_violation THEN v_error := SQLERRM; END;
    PERFORM pg_temp.record_test(
        'Events: a user with a confirmed booking cannot become that event''s organizer',
        v_error IS NOT NULL, COALESCE(v_error, 'UPDATE unexpectedly succeeded')
    );

    v_error := NULL;
    BEGIN
        INSERT INTO events (title, description, category, date, location, total_seats, price, organizer_id)
        VALUES ('Attendee Organizer', 'desc', 'tech', TIMESTAMPTZ '2027-03-01 10:00:00+06', 'Dhaka', 10, 100, 3);
    EXCEPTION WHEN check_violation THEN v_error := SQLERRM; END;
    PERFORM pg_temp.record_test(
        'Events: a new event cannot be organized by an attendee',
        v_error IS NOT NULL, COALESCE(v_error, 'INSERT unexpectedly succeeded')
    );

    -- New event: available_seats defaults to total_seats
    INSERT INTO events (title, description, category, date, location, total_seats, price, organizer_id)
    VALUES ('Trigger Test Event', 'Temporary event used by test.sql', 'tech',
            TIMESTAMPTZ '2027-03-01 10:00:00+06', 'Dhaka', 10, 100, 1)
    RETURNING id INTO v_new_event_id;

    PERFORM pg_temp.record_test(
        'Events: a new event starts with available_seats = total_seats',
        (SELECT available_seats FROM events WHERE id = v_new_event_id) = 10,
        format('event_id=%s, available_seats=%s, total_seats=10',
               v_new_event_id, (SELECT available_seats FROM events WHERE id = v_new_event_id))
    );

    -- Event 101: total 12, available 6 => 6 booked. Growing capacity to 15
    -- must keep those 6 seats booked. The bogus available_seats = 15 in the
    -- same statement must be ignored and replaced by 15 - 6 = 9.
    UPDATE events SET total_seats = 15, available_seats = 15 WHERE id = 101;

    PERFORM pg_temp.record_test(
        'Events: growing total_seats keeps booked seats; a supplied available_seats is ignored (becomes 9)',
        (SELECT available_seats FROM events WHERE id = 101) = 9,
        format('total_seats=15, available_seats=%s (expected 9 = 15 - 6 booked)',
               (SELECT available_seats FROM events WHERE id = 101))
    );

    v_error := NULL;
    BEGIN
        UPDATE events SET total_seats = 5 WHERE id = 101;  -- only 6 seats are booked
    EXCEPTION WHEN check_violation THEN v_error := SQLERRM; END;
    PERFORM pg_temp.record_test(
        'Events: total_seats cannot be reduced below the booked seats',
        v_error IS NOT NULL, COALESCE(v_error, 'UPDATE unexpectedly succeeded')
    );

    UPDATE events SET total_seats = 12 WHERE id = 101;

    PERFORM pg_temp.record_test(
        'Events: available_seats is recalculated when capacity is restored (back to 6)',
        (SELECT available_seats FROM events WHERE id = 101) = 6,
        format('total_seats=12, available_seats=%s (expected 6)',
               (SELECT available_seats FROM events WHERE id = 101))
    );

    DELETE FROM events WHERE id = v_new_event_id;

    -- --- CHECK constraints --------------------------------------------------
    v_error := NULL;
    BEGIN
        INSERT INTO users (name, email, password, role)
        VALUES ('Duplicate User', 'nadia@example.com', 'not-a-real-hash', 'attendee');
    EXCEPTION WHEN unique_violation THEN v_error := SQLERRM; END;
    PERFORM pg_temp.record_test(
        'Users: duplicate email is rejected (UNIQUE)',
        v_error IS NOT NULL, COALESCE(v_error, 'INSERT unexpectedly succeeded')
    );

    v_error := NULL;
    BEGIN
        INSERT INTO users (name, email, password, role)
        VALUES ('Case Duplicate', 'NADIA@EXAMPLE.COM', 'not-a-real-hash', 'attendee');
    EXCEPTION WHEN unique_violation THEN v_error := SQLERRM; END;
    PERFORM pg_temp.record_test(
        'Users: email uniqueness is case-insensitive',
        v_error IS NOT NULL, COALESCE(v_error, 'INSERT unexpectedly succeeded')
    );

    v_error := NULL;
    BEGIN
        INSERT INTO users (name, email, password, role)
        VALUES ('Bad Role', 'bad.role@example.com', 'not-a-real-hash', 'admin');
    EXCEPTION WHEN check_violation THEN v_error := SQLERRM; END;
    PERFORM pg_temp.record_test(
        'Users: role must be attendee or organizer (CHECK)',
        v_error IS NOT NULL, COALESCE(v_error, 'INSERT unexpectedly succeeded')
    );

    v_error := NULL;
    BEGIN
        INSERT INTO users (name, email, password)
        VALUES ('   ', 'blank.name@example.com', 'not-a-real-hash');
    EXCEPTION WHEN check_violation THEN v_error := SQLERRM; END;
    PERFORM pg_temp.record_test(
        'Users: blank name is rejected (CHECK)',
        v_error IS NOT NULL, COALESCE(v_error, 'INSERT unexpectedly succeeded')
    );

    v_error := NULL;
    BEGIN
        INSERT INTO users (name, email, password)
        VALUES ('No Password', 'no.password@example.com', '   ');
    EXCEPTION WHEN check_violation THEN v_error := SQLERRM; END;
    PERFORM pg_temp.record_test(
        'Users: blank password is rejected (CHECK)',
        v_error IS NOT NULL, COALESCE(v_error, 'INSERT unexpectedly succeeded')
    );

    v_error := NULL;
    BEGIN
        INSERT INTO events (title, description, category, date, location, total_seats, price, organizer_id)
        VALUES ('Zero Seats', 'desc', 'tech', TIMESTAMPTZ '2027-03-01 10:00:00+06', 'Dhaka', 0, 100, 1);
    EXCEPTION WHEN check_violation THEN v_error := SQLERRM; END;
    PERFORM pg_temp.record_test(
        'Events: total_seats must be positive (CHECK)',
        v_error IS NOT NULL, COALESCE(v_error, 'INSERT unexpectedly succeeded')
    );

    v_error := NULL;
    BEGIN
        INSERT INTO events (title, description, category, date, location, total_seats, price, organizer_id)
        VALUES ('Negative Price', 'desc', 'tech', TIMESTAMPTZ '2027-03-01 10:00:00+06', 'Dhaka', 10, -1, 1);
    EXCEPTION WHEN check_violation THEN v_error := SQLERRM; END;
    PERFORM pg_temp.record_test(
        'Events: price cannot be negative (CHECK)',
        v_error IS NOT NULL, COALESCE(v_error, 'INSERT unexpectedly succeeded')
    );

    v_error := NULL;
    BEGIN
        INSERT INTO events (title, description, category, date, location, total_seats, available_seats, price, organizer_id)
        VALUES ('Partial Seats', 'desc', 'tech', TIMESTAMPTZ '2027-03-01 10:00:00+06', 'Dhaka', 10, 4, 100, 1);
    EXCEPTION WHEN check_violation THEN v_error := SQLERRM; END;
    PERFORM pg_temp.record_test(
        'Events: a new event cannot start with fewer than total_seats available',
        v_error IS NOT NULL, COALESCE(v_error, 'INSERT unexpectedly succeeded')
    );

    v_error := NULL;
    SELECT available_seats INTO v_seats_before FROM events WHERE id = 101;
    BEGIN
        INSERT INTO bookings (event_id, attendee_id, tickets_booked)
        VALUES (101, 4, 0);
    EXCEPTION WHEN check_violation THEN v_error := SQLERRM; END;
    PERFORM pg_temp.record_test(
        'Bookings: tickets_booked must be at least 1 (CHECK)',
        v_error IS NOT NULL, COALESCE(v_error, 'INSERT unexpectedly succeeded')
    );

    v_error := NULL;
    BEGIN
        INSERT INTO bookings (event_id, attendee_id, tickets_booked)
        VALUES (101, 4, -4);
    EXCEPTION WHEN check_violation THEN v_error := SQLERRM; END;
    SELECT available_seats INTO v_seats_after FROM events WHERE id = 101;
    PERFORM pg_temp.record_test(
        'Bookings: negative tickets_booked is rejected (CHECK); seats stay unchanged',
        v_error IS NOT NULL AND v_seats_after = v_seats_before,
        format('%s; available_seats before=%s, after=%s',
               COALESCE(v_error, 'INSERT unexpectedly succeeded'), v_seats_before, v_seats_after)
    );

    -- --- Foreign keys -------------------------------------------------------
    v_error := NULL;
    BEGIN
        INSERT INTO bookings (event_id, attendee_id, tickets_booked)
        VALUES (9999, 5, 1);
    EXCEPTION WHEN foreign_key_violation THEN v_error := SQLERRM; END;
    PERFORM pg_temp.record_test(
        'Bookings: event_id must reference an existing event (FK)',
        v_error IS NOT NULL, COALESCE(v_error, 'INSERT unexpectedly succeeded')
    );

    v_error := NULL;
    SELECT available_seats INTO v_seats_before FROM events WHERE id = 101;
    BEGIN
        INSERT INTO bookings (event_id, attendee_id, tickets_booked)
        VALUES (101, 9999, 1);
    EXCEPTION WHEN foreign_key_violation THEN v_error := SQLERRM; END;
    SELECT available_seats INTO v_seats_after FROM events WHERE id = 101;

    PERFORM pg_temp.record_test(
        'Bookings: attendee_id must reference an existing user (FK); seats stay unchanged',
        v_error IS NOT NULL AND v_seats_after = v_seats_before,
        format('%s; available_seats before=%s, after=%s',
               COALESCE(v_error, 'INSERT unexpectedly succeeded'), v_seats_before, v_seats_after)
    );

    -- --- updated_at / created_at trigger behaviour --------------------------
    SELECT updated_at INTO v_ts_before FROM bookings WHERE id = 1;
    UPDATE bookings SET status = status WHERE id = 1;   -- valid no-op UPDATE
    SELECT updated_at INTO v_ts_after FROM bookings WHERE id = 1;

    PERFORM pg_temp.record_test(
        'Timestamps: bookings.updated_at advances automatically on UPDATE',
        v_ts_after > v_ts_before,
        format('before=%s, after=%s', v_ts_before, v_ts_after)
    );

    SELECT created_at INTO v_ts_before FROM events WHERE id = 101;
    UPDATE events SET created_at = TIMESTAMPTZ '2000-01-01 00:00:00+06' WHERE id = 101;
    SELECT created_at INTO v_ts_after FROM events WHERE id = 101;

    PERFORM pg_temp.record_test(
        'Timestamps: events.created_at cannot be rewritten by an UPDATE',
        v_ts_after = v_ts_before,
        format('before=%s, after=%s', v_ts_before, v_ts_after)
    );

    -- --- users: organizer role cannot be removed while they own events ------
    v_error := NULL;
    BEGIN
        UPDATE users SET role = 'attendee' WHERE id = 1;   -- Farah organizes 101, 103, 105
    EXCEPTION WHEN check_violation THEN v_error := SQLERRM; END;
    PERFORM pg_temp.record_test(
        'Users: an organizer who still owns events cannot be demoted',
        v_error IS NOT NULL, COALESCE(v_error, 'UPDATE unexpectedly succeeded')
    );

    INSERT INTO users (name, email, password, role)
    VALUES ('Temp Organizer', 'temp.organizer@example.com', 'not-a-real-hash', 'organizer')
    RETURNING id INTO v_new_user_id;

    UPDATE users SET role = 'attendee' WHERE id = v_new_user_id;

    PERFORM pg_temp.record_test(
        'Users: an organizer without events can be demoted to attendee',
        (SELECT role FROM users WHERE id = v_new_user_id) = 'attendee',
        format('user_id=%s, role=%s', v_new_user_id, (SELECT role FROM users WHERE id = v_new_user_id))
    );

    DELETE FROM users WHERE id = v_new_user_id;
END;
$$;

-- ============================================================================
-- 8. Report
-- ============================================================================
SELECT test_no, status, test_name, detail
FROM pg_temp.test_results
ORDER BY test_no;

SELECT COUNT(*)                                AS total_tests,
       COUNT(*) FILTER (WHERE status = 'PASS') AS passed,
       COUNT(*) FILTER (WHERE status = 'FAIL') AS failed
FROM pg_temp.test_results;

-- Make a failing test impossible to miss.
DO $$
DECLARE
    v_failed INTEGER;
BEGIN
    SELECT COUNT(*) INTO v_failed FROM pg_temp.test_results WHERE status = 'FAIL';
    IF v_failed > 0 THEN
        RAISE EXCEPTION '% test(s) FAILED - see the results table above', v_failed;
    END IF;
END;
$$;

-- Undo every change made by the tests. The seeded data stays untouched.
ROLLBACK;

-- Identity sequences are not transactional, so test INSERTs advance them even
-- though the rows were rolled back. Reset each sequence to the seeded maximum
-- (the next generated id will be max + 1) so a passing run leaves no trace.
SELECT setval(pg_get_serial_sequence('users',    'id'), (SELECT MAX(id) FROM users));
SELECT setval(pg_get_serial_sequence('events',   'id'), (SELECT MAX(id) FROM events));
SELECT setval(pg_get_serial_sequence('bookings', 'id'), (SELECT MAX(id) FROM bookings));
