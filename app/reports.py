"""Analysis queries shown on the Reports page (same queries as sql/03_queries.sql)."""

REPORTS = [
    {
        "key": "centre-doses",
        "title": "Doses given by each centre",
        "concepts": "INNER JOIN, COUNT, COUNT(DISTINCT), GROUP BY, ORDER BY",
        "sql": """SELECT vc.centre_name, vc.centre_type, vc.city,
       COUNT(d.record_id)           AS doses_given,
       COUNT(DISTINCT d.citizen_id) AS citizens_served
FROM Vaccination_Centre vc
JOIN Dose_Record d ON d.centre_id = vc.centre_id
GROUP BY vc.centre_id, vc.centre_name, vc.centre_type, vc.city
ORDER BY doses_given DESC""",
    },
    {
        "key": "city-coverage",
        "title": "Vaccination coverage by city",
        "concepts": "LEFT JOIN, COUNT(DISTINCT), arithmetic on aggregates",
        "sql": """SELECT c.city,
       COUNT(DISTINCT c.citizen_id) AS registered,
       COUNT(DISTINCT d.citizen_id) AS vaccinated_at_least_once,
       ROUND(100 * COUNT(DISTINCT d.citizen_id) / COUNT(DISTINCT c.citizen_id), 1) AS coverage_pct
FROM Citizen c
LEFT JOIN Dose_Record d ON d.citizen_id = c.citizen_id
GROUP BY c.city
ORDER BY coverage_pct DESC""",
    },
    {
        "key": "age-groups",
        "title": "Doses by age group and vaccine",
        "concepts": "VIEW citizen_details (derived attribute: age), JOIN, GROUP BY two columns",
        "sql": """SELECT cd.age_group, v.vaccine_name, COUNT(*) AS doses_given
FROM Dose_Record d
JOIN citizen_details cd ON cd.citizen_id = d.citizen_id
JOIN Vaccine v          ON v.vaccine_id  = d.vaccine_id
GROUP BY cd.age_group, v.vaccine_name
ORDER BY cd.age_group, doses_given DESC""",
    },
    {
        "key": "overdue",
        "title": "Citizens overdue for their next dose (not re-booked)",
        "concepts": "VIEW next_dose_due, correlated NOT EXISTS subquery, DATEDIFF",
        "sql": """SELECT n.citizen_id, n.full_name, n.city, n.vaccine_name, n.doses_taken,
       n.next_due_on, DATEDIFF(CURDATE(), n.next_due_on) AS days_overdue
FROM next_dose_due n
WHERE n.next_due_on < CURDATE()
  AND NOT EXISTS (SELECT 1
                  FROM Appointment a
                  JOIN Slot s ON s.centre_id = a.centre_id AND s.slot_date = a.slot_date
                             AND s.slot_time = a.slot_time
                  WHERE a.citizen_id = n.citizen_id
                    AND s.vaccine_id = n.vaccine_id
                    AND a.status = 'Booked')
ORDER BY days_overdue DESC""",
    },
    {
        "key": "no-shows",
        "title": "Centres with a no-show rate above 5 %",
        "concepts": "JOIN, conditional aggregation (SUM + CASE), GROUP BY, HAVING",
        "sql": """SELECT vc.centre_name,
       COUNT(*) AS past_appointments,
       SUM(CASE WHEN a.status = 'No-show' THEN 1 ELSE 0 END) AS no_shows,
       ROUND(100 * SUM(CASE WHEN a.status = 'No-show' THEN 1 ELSE 0 END) / COUNT(*), 1) AS no_show_pct
FROM Appointment a
JOIN Vaccination_Centre vc ON vc.centre_id = a.centre_id
WHERE a.status IN ('Completed', 'No-show')
GROUP BY vc.centre_id, vc.centre_name
HAVING no_show_pct > 5
ORDER BY no_show_pct DESC""",
    },
    {
        "key": "stock-alerts",
        "title": "Stock batches that need attention",
        "concepts": "JOIN, CASE, date arithmetic, ORDER BY",
        "sql": """SELECT vc.centre_name, v.vaccine_name, cs.batch_no, cs.quantity, cs.expiry_date,
       DATEDIFF(cs.expiry_date, CURDATE()) AS days_to_expiry,
       CASE
           WHEN cs.quantity = 0 THEN 'Exhausted'
           WHEN cs.expiry_date <= CURDATE() + INTERVAL 60 DAY AND cs.quantity > 0 THEN 'Use soon - expiring'
           ELSE 'Low stock - reorder'
       END AS alert
FROM Centre_Stock cs
JOIN Vaccination_Centre vc ON vc.centre_id = cs.centre_id
JOIN Vaccine v            ON v.vaccine_id  = cs.vaccine_id
WHERE cs.quantity < 10 OR cs.expiry_date <= CURDATE() + INTERVAL 60 DAY
ORDER BY cs.expiry_date, cs.quantity""",
    },
    {
        "key": "adverse-events",
        "title": "Adverse-event rate by vaccine",
        "concepts": "LEFT JOIN, COUNT on a nullable column, conditional aggregation",
        "sql": """SELECT v.vaccine_name,
       COUNT(DISTINCT d.record_id) AS doses_given,
       COUNT(ae.event_id)          AS adverse_events,
       ROUND(100 * COUNT(ae.event_id) / COUNT(DISTINCT d.record_id), 2) AS event_rate_pct,
       SUM(CASE WHEN ae.severity = 'Mild'     THEN 1 ELSE 0 END) AS mild,
       SUM(CASE WHEN ae.severity = 'Moderate' THEN 1 ELSE 0 END) AS moderate,
       SUM(CASE WHEN ae.severity = 'Severe'   THEN 1 ELSE 0 END) AS severe
FROM Vaccine v
JOIN Dose_Record d         ON d.vaccine_id = v.vaccine_id
LEFT JOIN Adverse_Event ae ON ae.record_id = d.record_id
GROUP BY v.vaccine_id, v.vaccine_name
ORDER BY event_rate_pct DESC""",
    },
    {
        "key": "worker-ranking",
        "title": "Health workers ranked within their centre",
        "concepts": "JOIN, GROUP BY, window function RANK() OVER (PARTITION BY ...)",
        "sql": """SELECT vc.centre_name, hw.worker_name, hw.role,
       COUNT(d.record_id) AS doses_given,
       RANK() OVER (PARTITION BY vc.centre_id ORDER BY COUNT(d.record_id) DESC) AS rank_in_centre
FROM Health_Worker hw
JOIN Vaccination_Centre vc ON vc.centre_id = hw.centre_id
LEFT JOIN Dose_Record d    ON d.worker_id  = hw.worker_id
GROUP BY vc.centre_id, vc.centre_name, hw.worker_id, hw.worker_name, hw.role
ORDER BY vc.centre_name, rank_in_centre""",
    },
    {
        "key": "unvaccinated",
        "title": "Registered citizens with no dose yet",
        "concepts": "Nested query with NOT IN",
        "sql": """SELECT citizen_id, CONCAT(first_name, ' ', last_name) AS full_name, city, registered_on
FROM Citizen
WHERE citizen_id NOT IN (SELECT DISTINCT citizen_id FROM Dose_Record)
ORDER BY registered_on""",
    },
    {
        "key": "above-average",
        "title": "Centres that gave more doses than the average centre",
        "concepts": "Nested subquery in HAVING, derived table, AVG",
        "sql": """SELECT vc.centre_name, COUNT(*) AS doses_given
FROM Dose_Record d
JOIN Vaccination_Centre vc ON vc.centre_id = d.centre_id
GROUP BY vc.centre_id, vc.centre_name
HAVING COUNT(*) > (SELECT AVG(per_centre.cnt)
                   FROM (SELECT COUNT(*) AS cnt FROM Dose_Record GROUP BY centre_id) AS per_centre)
ORDER BY doses_given DESC""",
    },
    {
        "key": "drive-trend",
        "title": "Month-wise doses for each drive",
        "concepts": "4-table JOIN, DATE_FORMAT, GROUP BY",
        "sql": """SELECT dr.drive_name, DATE_FORMAT(d.date_given, '%Y-%m') AS month, COUNT(*) AS doses_given
FROM Dose_Record d
JOIN Appointment a ON a.appt_id = d.appt_id
JOIN Slot s        ON s.centre_id = a.centre_id AND s.slot_date = a.slot_date AND s.slot_time = a.slot_time
JOIN Drive dr      ON dr.drive_id = s.drive_id
GROUP BY dr.drive_name, month
ORDER BY dr.drive_name, month""",
    },
    {
        "key": "top-vaccine-city",
        "title": "Most-given vaccine in each city",
        "concepts": "Correlated subquery with >= ALL",
        "sql": """SELECT c.city, v.vaccine_name, COUNT(*) AS doses_given
FROM Dose_Record d
JOIN Citizen c ON c.citizen_id = d.citizen_id
JOIN Vaccine v ON v.vaccine_id = d.vaccine_id
GROUP BY c.city, v.vaccine_name
HAVING COUNT(*) >= ALL (SELECT COUNT(*)
                        FROM Dose_Record d2
                        JOIN Citizen c2 ON c2.citizen_id = d2.citizen_id
                        WHERE c2.city = c.city
                        GROUP BY d2.vaccine_id)
ORDER BY c.city""",
    },
    {
        "key": "slot-fill",
        "title": "Slot utilisation by centre",
        "concepts": "Aggregates on expressions, GROUP BY, ORDER BY",
        "sql": """SELECT vc.centre_name,
       COUNT(*)            AS slots_opened,
       SUM(s.booked_count) AS seats_booked,
       SUM(s.capacity)     AS seats_offered,
       ROUND(100 * SUM(s.booked_count) / SUM(s.capacity), 1) AS fill_pct
FROM Slot s
JOIN Vaccination_Centre vc ON vc.centre_id = s.centre_id
GROUP BY vc.centre_id, vc.centre_name
ORDER BY fill_pct DESC""",
    },
    {
        "key": "fully-vaccinated",
        "title": "Fully vaccinated citizens per vaccine",
        "concepts": "Querying the VIEW fully_vaccinated_citizens",
        "sql": """SELECT vaccine_name, COUNT(*) AS fully_vaccinated
FROM fully_vaccinated_citizens
GROUP BY vaccine_name
ORDER BY fully_vaccinated DESC""",
    },
    {
        "key": "busiest-day",
        "title": "Busiest day at each centre",
        "concepts": "VIEW centre_daily_summary, correlated subquery with MAX",
        "sql": """SELECT centre_name, date_given AS busiest_day, doses_given, capacity_used_pct
FROM centre_daily_summary s
WHERE doses_given = (SELECT MAX(doses_given) FROM centre_daily_summary WHERE centre_id = s.centre_id)
ORDER BY doses_given DESC""",
    },
]

REPORTS_BY_KEY = {r["key"]: r for r in REPORTS}
