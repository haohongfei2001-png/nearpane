WITH RECURSIVE
clock(t) AS (SELECT CAST((unixepoch()+28800)/86400 AS INTEGER)),
cal(d) AS (SELECT t FROM clock UNION ALL SELECT d-1 FROM cal,clock WHERE d>t-29),
days AS (SELECT usage_days.* FROM usage_days,clock WHERE day BETWEEN t-89 AND t),
people AS (
 SELECT installation,min(first_day) AS first_day,max(day) AS last_day,
   max(CASE WHEN flags>0 THEN day END) AS active,
   sum(CASE WHEN flags>0 AND day>=t-6 THEN 1 ELSE 0 END) AS weekly,
   max(CASE WHEN day>=t-29 AND flags&1 THEN 1 ELSE 0 END) AS camera,
   max(CASE WHEN day>=t-29 AND flags&2 THEN 1 ELSE 0 END) AS notes,
   max(CASE WHEN day>=t-29 AND flags&4 THEN 1 ELSE 0 END) AS tasks,
   max(CASE WHEN day>=t-29 AND flags&8 THEN 1 ELSE 0 END) AS music,
   max(CASE WHEN day>=t-29 AND flags&16 THEN 1 ELSE 0 END) AS dot,
   max(CASE WHEN day-first_day=1 AND flags>0 THEN 1 ELSE 0 END) AS d1,
   max(CASE WHEN day-first_day=7 AND flags>0 THEN 1 ELSE 0 END) AS d7,
   max(CASE WHEN day-first_day=30 AND flags>0 THEN 1 ELSE 0 END) AS d30
 FROM days,clock GROUP BY installation
), cohorts(n) AS (VALUES (1),(7),(30)),
daily AS (
 SELECT day,count(*) AS running,count(*) FILTER(WHERE flags>0) AS users
 FROM days,clock WHERE day>=t-29 GROUP BY day
), fresh AS (SELECT first_day,count(*) AS installs FROM people GROUP BY first_day),
base AS (
SELECT 'day' AS kind,d AS label,coalesce(running,0) AS a,coalesce(users,0) AS b,
       coalesce(installs,0) AS c FROM cal LEFT JOIN daily ON day=d LEFT JOIN fresh ON first_day=d
UNION ALL SELECT 'active',t,count(*) FILTER(WHERE weekly>0),
       count(*) FILTER(WHERE active>=t-29),count(*) FILTER(WHERE weekly>=3)
 FROM clock LEFT JOIN people ON 1 GROUP BY t
UNION ALL SELECT 'total',0,activations,0,0 FROM usage_totals
)
SELECT * FROM base
UNION ALL SELECT 'features',1,coalesce(sum(camera),0),coalesce(sum(notes),0),coalesce(sum(tasks),0) FROM people
UNION ALL SELECT 'features',2,coalesce(sum(music),0),coalesce(sum(dot),0),0 FROM people
UNION ALL SELECT 'retention',n,count(installation),
       coalesce(sum(CASE n WHEN 1 THEN d1 WHEN 7 THEN d7 ELSE d30 END),0),0
 FROM cohorts CROSS JOIN clock LEFT JOIN people ON first_day BETWEEN t-n-30 AND t-n-1 GROUP BY n
UNION ALL SELECT 'build',build,count(*),0,0
 FROM days JOIN people USING(installation) CROSS JOIN clock
 WHERE day=last_day AND day>=t-29 GROUP BY build
ORDER BY 1,2;
