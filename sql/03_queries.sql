-- =====================================================================
--  VACCINATION DRIVE TRACKER  -  03_queries.sql
--  SQL queries and data analysis (run after 01_schema.sql and 02_data.sql)
--  Each query: the question in plain English, the SQL, and the concepts used.
--  Take a screenshot of each output for section 3.3 of the report.
-- =====================================================================
USE vaccination_drive;

-- ---------------------------------------------------------------------
-- Query 1: How many doses has each centre given, and how many distinct
--          citizens has it served?
-- Concepts: INNER JOIN, COUNT, COUNT(DISTINCT), GROUP BY, ORDER BY
-- ---------------------------------------------------------------------
SELECT vc.centre_name,
       vc.centre_type,
       vc.city,
       COUNT(d.record_id)           AS doses_given,
       COUNT(DISTINCT d.citizen_id) AS citizens_served
FROM Vaccination_Centre vc
JOIN Dose_Record d ON d.centre_id = vc.centre_id
GROUP BY vc.centre_id, vc.centre_name, vc.centre_type, vc.city
ORDER BY doses_given DESC;

-- ---------------------------------------------------------------------
-- Query 2: What is the vaccination coverage in each city?
--          (registered citizens vs. citizens with at least one dose)
-- Concepts: LEFT JOIN, COUNT(DISTINCT), arithmetic on aggregates, ROUND
-- ---------------------------------------------------------------------
SELECT c.city,
       COUNT(DISTINCT c.citizen_id) AS registered,
       COUNT(DISTINCT d.citizen_id) AS vaccinated_at_least_once,
       ROUND(100 * COUNT(DISTINCT d.citizen_id) / COUNT(DISTINCT c.citizen_id), 1) AS coverage_pct
FROM Citizen c
LEFT JOIN Dose_Record d ON d.citizen_id = c.citizen_id
GROUP BY c.city
ORDER BY coverage_pct DESC;

-- ---------------------------------------------------------------------
-- Query 3: How are the doses distributed across age groups and vaccines?
-- Concepts: VIEW (citizen_details: derived attribute age), JOIN,
--           GROUP BY on two columns
-- ---------------------------------------------------------------------
SELECT cd.age_group,
       v.vaccine_name,
       COUNT(*) AS doses_given
FROM Dose_Record d
JOIN citizen_details cd ON cd.citizen_id = d.citizen_id
JOIN Vaccine v          ON v.vaccine_id  = d.vaccine_id
GROUP BY cd.age_group, v.vaccine_name
ORDER BY cd.age_group, doses_given DESC;

-- ---------------------------------------------------------------------
-- Query 4: Which citizens are OVERDUE for their next dose and have not
--          booked an upcoming appointment for it?
-- Concepts: VIEW (next_dose_due), correlated NOT EXISTS subquery, DATEDIFF
-- ---------------------------------------------------------------------
SELECT n.citizen_id,
       n.full_name,
       n.city,
       n.vaccine_name,
       n.doses_taken,
       n.next_due_on,
       DATEDIFF(CURDATE(), n.next_due_on) AS days_overdue
FROM next_dose_due n
WHERE n.next_due_on < CURDATE()
  AND NOT EXISTS (SELECT 1
                  FROM Appointment a
                  JOIN Slot s ON s.centre_id = a.centre_id AND s.slot_date = a.slot_date
                             AND s.slot_time = a.slot_time
                  WHERE a.citizen_id = n.citizen_id
                    AND s.vaccine_id = n.vaccine_id
                    AND a.status = 'Booked')
ORDER BY days_overdue DESC;

-- ---------------------------------------------------------------------
-- Query 5: Which centres have a no-show rate above 5 %?
-- Concepts: JOIN, SUM with CASE (conditional aggregation), GROUP BY, HAVING
-- ---------------------------------------------------------------------
SELECT vc.centre_name,
       COUNT(*) AS past_appointments,
       SUM(CASE WHEN a.status = 'No-show' THEN 1 ELSE 0 END) AS no_shows,
       ROUND(100 * SUM(CASE WHEN a.status = 'No-show' THEN 1 ELSE 0 END) / COUNT(*), 1) AS no_show_pct
FROM Appointment a
JOIN Vaccination_Centre vc ON vc.centre_id = a.centre_id
WHERE a.status IN ('Completed', 'No-show')
GROUP BY vc.centre_id, vc.centre_name
HAVING no_show_pct > 5
ORDER BY no_show_pct DESC;

-- ---------------------------------------------------------------------
-- Query 6: Which stock batches need attention - low stock (< 10 doses)
--          or expiring within the next 60 days?
-- Concepts: JOIN, CASE, date arithmetic, OR in WHERE, ORDER BY
-- ---------------------------------------------------------------------
SELECT vc.centre_name,
       v.vaccine_name,
       cs.batch_no,
       cs.quantity,
       cs.expiry_date,
       DATEDIFF(cs.expiry_date, CURDATE()) AS days_to_expiry,
       CASE
           WHEN cs.quantity = 0                                 THEN 'Exhausted'
           WHEN cs.expiry_date <= CURDATE() + INTERVAL 60 DAY
                AND cs.quantity > 0                             THEN 'Use soon - expiring'
           ELSE 'Low stock - reorder'
       END AS alert
FROM Centre_Stock cs
JOIN Vaccination_Centre vc ON vc.centre_id = cs.centre_id
JOIN Vaccine v            ON v.vaccine_id  = cs.vaccine_id
WHERE cs.quantity < 10
   OR cs.expiry_date <= CURDATE() + INTERVAL 60 DAY
ORDER BY cs.expiry_date, cs.quantity;

-- ---------------------------------------------------------------------
-- Query 7: What is the adverse-event rate of each vaccine, and how severe?
-- Concepts: LEFT JOIN, COUNT on nullable column, conditional aggregation
-- ---------------------------------------------------------------------
SELECT v.vaccine_name,
       COUNT(DISTINCT d.record_id) AS doses_given,
       COUNT(ae.event_id)          AS adverse_events,
       ROUND(100 * COUNT(ae.event_id) / COUNT(DISTINCT d.record_id), 2) AS event_rate_pct,
       SUM(CASE WHEN ae.severity = 'Mild'     THEN 1 ELSE 0 END) AS mild,
       SUM(CASE WHEN ae.severity = 'Moderate' THEN 1 ELSE 0 END) AS moderate,
       SUM(CASE WHEN ae.severity = 'Severe'   THEN 1 ELSE 0 END) AS severe
FROM Vaccine v
JOIN Dose_Record d        ON d.vaccine_id = v.vaccine_id
LEFT JOIN Adverse_Event ae ON ae.record_id = d.record_id
GROUP BY v.vaccine_id, v.vaccine_name
ORDER BY event_rate_pct DESC;

-- ---------------------------------------------------------------------
-- Query 8: Rank health workers by the number of doses they gave
--          (rank within their own centre).
-- Concepts: JOIN, GROUP BY, window function RANK() OVER (PARTITION BY)
-- ---------------------------------------------------------------------
SELECT vc.centre_name,
       hw.worker_name,
       hw.role,
       COUNT(d.record_id) AS doses_given,
       RANK() OVER (PARTITION BY vc.centre_id ORDER BY COUNT(d.record_id) DESC) AS rank_in_centre
FROM Health_Worker hw
JOIN Vaccination_Centre vc ON vc.centre_id = hw.centre_id
LEFT JOIN Dose_Record d    ON d.worker_id  = hw.worker_id
GROUP BY vc.centre_id, vc.centre_name, hw.worker_id, hw.worker_name, hw.role
ORDER BY vc.centre_name, rank_in_centre;

-- ---------------------------------------------------------------------
-- Query 9: Which registered citizens have not received any dose yet?
-- Concepts: nested query with NOT IN
-- ---------------------------------------------------------------------
SELECT citizen_id,
       CONCAT(first_name, ' ', last_name) AS full_name,
       city,
       registered_on
FROM Citizen
WHERE citizen_id NOT IN (SELECT DISTINCT citizen_id FROM Dose_Record)
ORDER BY registered_on;

-- ---------------------------------------------------------------------
-- Query 10: Which centres gave MORE doses than the average centre?
-- Concepts: nested subquery in HAVING, derived table, AVG
-- ---------------------------------------------------------------------
SELECT vc.centre_name,
       COUNT(*) AS doses_given
FROM Dose_Record d
JOIN Vaccination_Centre vc ON vc.centre_id = d.centre_id
GROUP BY vc.centre_id, vc.centre_name
HAVING COUNT(*) > (SELECT AVG(per_centre.cnt)
                   FROM (SELECT COUNT(*) AS cnt
                         FROM Dose_Record
                         GROUP BY centre_id) AS per_centre)
ORDER BY doses_given DESC;

-- ---------------------------------------------------------------------
-- Query 11: Month-wise trend of doses given for each drive.
-- Concepts: multi-table JOIN (Dose_Record -> Appointment -> Slot -> Drive),
--           DATE_FORMAT, GROUP BY
-- ---------------------------------------------------------------------
SELECT dr.drive_name,
       DATE_FORMAT(d.date_given, '%Y-%m') AS month,
       COUNT(*) AS doses_given
FROM Dose_Record d
JOIN Appointment a ON a.appt_id = d.appt_id
JOIN Slot s        ON s.centre_id = a.centre_id AND s.slot_date = a.slot_date
                  AND s.slot_time = a.slot_time
JOIN Drive dr      ON dr.drive_id = s.drive_id
GROUP BY dr.drive_name, month
ORDER BY dr.drive_name, month;

-- ---------------------------------------------------------------------
-- Query 12: Which is the most-given vaccine in each city?
-- Concepts: correlated subquery with >= ALL
-- ---------------------------------------------------------------------
SELECT c.city, v.vaccine_name, COUNT(*) AS doses_given
FROM Dose_Record d
JOIN Citizen c ON c.citizen_id = d.citizen_id
JOIN Vaccine v ON v.vaccine_id = d.vaccine_id
GROUP BY c.city, v.vaccine_name
HAVING COUNT(*) >= ALL (SELECT COUNT(*)
                        FROM Dose_Record d2
                        JOIN Citizen c2 ON c2.citizen_id = d2.citizen_id
                        WHERE c2.city = c.city
                        GROUP BY d2.vaccine_id)
ORDER BY c.city;

-- ---------------------------------------------------------------------
-- Query 13: How well are slots being used? Average fill % per centre,
--           and the busiest day of the week.
-- Concepts: aggregate on expression, DAYNAME, GROUP BY, ORDER BY
-- ---------------------------------------------------------------------
SELECT vc.centre_name,
       COUNT(*) AS slots_opened,
       SUM(s.booked_count) AS seats_booked,
       SUM(s.capacity)     AS seats_offered,
       ROUND(100 * SUM(s.booked_count) / SUM(s.capacity), 1) AS fill_pct
FROM Slot s
JOIN Vaccination_Centre vc ON vc.centre_id = s.centre_id
GROUP BY vc.centre_id, vc.centre_name
ORDER BY fill_pct DESC;

SELECT DAYNAME(date_given) AS day_of_week,
       COUNT(*)            AS doses_given
FROM Dose_Record
GROUP BY DAYNAME(date_given), WEEKDAY(date_given)
ORDER BY WEEKDAY(date_given);

-- ---------------------------------------------------------------------
-- Query 14: Using the views - fully vaccinated citizens per vaccine, and
--           the busiest single day at each centre.
-- Concepts: querying VIEWS, MAX, correlated subquery
-- ---------------------------------------------------------------------
SELECT vaccine_name, COUNT(*) AS fully_vaccinated
FROM fully_vaccinated_citizens
GROUP BY vaccine_name
ORDER BY fully_vaccinated DESC;

SELECT centre_name, date_given AS busiest_day, doses_given, capacity_used_pct
FROM centre_daily_summary s
WHERE doses_given = (SELECT MAX(doses_given)
                     FROM centre_daily_summary
                     WHERE centre_id = s.centre_id)
ORDER BY doses_given DESC;

-- ---------------------------------------------------------------------
-- Query 15: Stored procedure - is a citizen eligible for a vaccine?
-- Concepts: STORED PROCEDURE with IF / ELSEIF logic
-- ---------------------------------------------------------------------
CALL check_eligibility(1, 4);
CALL check_eligibility(2, 1);


-- =====================================================================
--  TRIGGER DEMONSTRATIONS
--  Run these one at a time and screenshot the result / error message.
--  They are wrapped in a transaction and rolled back so your data stays
--  the same after the demo.
-- =====================================================================

-- Demo A: recording a dose reduces stock automatically (trg_dose_after_insert)
START TRANSACTION;
SELECT batch_no, quantity FROM Centre_Stock
WHERE centre_id = 1 AND vaccine_id = 3 AND batch_no = 'FLU-110-B';   -- before

INSERT INTO Dose_Record (citizen_id, vaccine_id, dose_number, centre_id, batch_no, worker_id, date_given)
SELECT c.citizen_id, 3, 1, 1, 'FLU-110-B', 2, CURDATE()
FROM Citizen c
WHERE NOT EXISTS (SELECT 1 FROM Dose_Record d WHERE d.citizen_id = c.citizen_id AND d.vaccine_id = 3)
  AND TIMESTAMPDIFF(YEAR, c.dob, CURDATE()) >= 1
LIMIT 1;

SELECT batch_no, quantity FROM Centre_Stock
WHERE centre_id = 1 AND vaccine_id = 3 AND batch_no = 'FLU-110-B';   -- after: one less
ROLLBACK;

-- Demo B: a second dose given too early is rejected (trg_dose_before_insert)
--   Expected error: "Minimum gap between doses has not been completed"
START TRANSACTION;
INSERT INTO Dose_Record (citizen_id, vaccine_id, dose_number, centre_id, batch_no, worker_id, date_given)
SELECT n.citizen_id, n.vaccine_id, n.doses_taken + 1, d.centre_id, d.batch_no, d.worker_id,
       n.last_dose_on + INTERVAL 1 DAY
FROM next_dose_due n
JOIN Dose_Record d ON d.citizen_id = n.citizen_id AND d.vaccine_id = n.vaccine_id
                  AND d.dose_number = n.doses_taken
WHERE n.vaccine_id = 2
LIMIT 1;
ROLLBACK;

-- Demo C: booking a full slot is rejected (trg_appointment_before_insert)
--   Expected error: "Booking failed: this slot is already full"
START TRANSACTION;
INSERT INTO Slot (centre_id, slot_date, slot_time, vaccine_id, drive_id, capacity)
VALUES (3, '2027-01-04', '16:00:00', 3, 2, 1);                       -- a slot with only 1 seat
INSERT INTO Appointment (citizen_id, centre_id, slot_date, slot_time, dose_number)
VALUES (10, 3, '2027-01-04', '16:00:00', 1);                         -- takes the only seat
SELECT * FROM Slot WHERE centre_id = 3 AND slot_date = '2027-01-04'; -- booked_count = 1
INSERT INTO Appointment (citizen_id, centre_id, slot_date, slot_time, dose_number)
VALUES (11, 3, '2027-01-04', '16:00:00', 1);                         -- rejected: slot full
ROLLBACK;

-- Demo D: a child cannot book a COVID-19 vaccine slot (age check in trigger)
--   Expected error: "Booking failed: citizen is below the minimum age for this vaccine"
START TRANSACTION;
INSERT INTO Slot (centre_id, slot_date, slot_time, vaccine_id, drive_id, capacity)
VALUES (2, '2027-01-04', '16:00:00', 1, 1, 5);
INSERT INTO Appointment (citizen_id, centre_id, slot_date, slot_time, dose_number)
SELECT citizen_id, 2, '2027-01-04', '16:00:00', 1
FROM citizen_details WHERE age < 18 LIMIT 1;
ROLLBACK;
