# Vaccination Drive Tracker

DBMS Micro Project (26CS3IPDBM), BMS College of Engineering.

A MySQL database plus a Flask web app for running vaccination drives. It tracks citizens, centres,
slots, appointments, doses, vaccine stock and side effects, and analyzes the data: coverage,
overdue doses, no-shows, stock alerts and adverse-event rates.

## Project structure

```
sql/
  01_schema.sql    tables + constraints, 5 triggers, 4 views, 1 stored procedure
  02_data.sql      sample data (120 citizens, 6 centres, 5 vaccines, 4 drives, ~200 appointments)
  03_queries.sql   15 analysis queries + trigger demonstrations
app/
  app.py           Flask routes (backend)
  db.py            MySQL connection helpers (PyMySQL)
  config.py        database settings
  reports.py       queries shown on the Reports page
  templates/       HTML pages (Bootstrap 5 + Chart.js)
  static/style.css
```

## 1. Install MySQL (once)

1. Download **MySQL Community Server 8.4 LTS** (Windows MSI Installer) from
   https://dev.mysql.com/downloads/mysql/. Click "No thanks, just start my download".
2. Run it and choose **Typical**. In the MySQL Configurator that opens next:
   - Development Computer, port **3306**
   - set a **root password** and write it down
   - configure as a Windows Service that starts at system startup
   - click **Execute**, then **Finish**
3. Install **MySQL Workbench** from https://dev.mysql.com/downloads/workbench/.
4. (Optional) Add `C:\Program Files\MySQL\MySQL Server 8.4\bin` to your user **Path** so
   `mysql -u root -p` works in a terminal.

## 2. Create the database

**In MySQL Workbench:** open the *Local instance 3306* connection. For each of
`sql/01_schema.sql` and then `sql/02_data.sql`: **File → Open SQL Script**, then click the lightning
bolt ⚡ (Execute all).

**Or from a terminal** (in this folder):

```
mysql -u root -p -e "source sql/01_schema.sql"
mysql -u root -p -e "source sql/02_data.sql"
```

## 3. Run the web app

```
pip install -r requirements.txt
cd app
$env:DB_PASSWORD = "your_mysql_root_password"     # PowerShell (or edit config.py)
python app.py
```

Open http://127.0.0.1:5000

## Pages

| Page | What it does | DBMS concepts shown |
|---|---|---|
| Dashboard | KPIs, charts, overdue list, stock alerts | aggregates, views, subqueries |
| Citizens | search, register (with up to 2 phone numbers) | multivalued attribute, transaction |
| Citizen profile | doses, appointments, eligibility per vaccine | stored procedure `check_eligibility` |
| Book Slot | check eligibility, pick an open slot | triggers: slot-full and age checks |
| Appointments | record dose, mark no-show / cancel | triggers: stock reduction, seat release |
| Slots / Stock | open new slots, receive stock batches | weak entity, CHECK constraints |
| Reports | 15 analysis queries with their SQL and live results | joins, nested queries, GROUP BY / HAVING, window functions |

The sample data is dated up to December 2026, so "overdue" and "upcoming" results depend on today's date.
