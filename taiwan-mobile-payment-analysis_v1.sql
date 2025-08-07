-- 檢查全部資料
SELECT * FROM tw_mobilepayment_data;

UPDATE tw_mobilepayment_data
SET "(cleaned)gmv_by_agent" = (REPLACE("gmv_by_agent", ',', '')::BIGINT * 1000)::TEXT
WHERE "(cleaned)gmv_by_agent" = '#VALUE!';

UPDATE tw_mobilepayment_data
SET "(cleaned)cross_border_remittance_amount" = (REPLACE("cross_border_remittance_amount", ',', '')::BIGINT * 1000)::TEXT
WHERE "(cleaned)cross_border_remittance_amount" = '#VALUE!';

UPDATE tw_mobilepayment_data
SET "(cleaned)stored_value_received" = (REPLACE("stored_value_received", ',', '')::BIGINT * 1000)::TEXT
WHERE "(cleaned)stored_value_received" = '#VALUE!';

UPDATE tw_mobilepayment_data
SET "(cleaned)agent_balance" = (REPLACE("agent_balance", ',', '')::BIGINT * 1000)::TEXT
WHERE "(cleaned)agent_balance" = '#VALUE!';

-- 檢查筆數
SELECT COUNT(*) AS counts
FROM tw_mobilepayment_data;

-- 查看資料表有哪些欄位與型別
SELECT 
    column_name, 
    data_type, 
    is_nullable, 
    character_maximum_length
FROM 
    information_schema.columns
WHERE 
    table_name = 'tw_mobilepayment_data_staging';

-- 創建staging
DROP TABLE IF EXISTS tw_mobilepayment_data_staging;

CREATE TABLE tw_mobilepayment_data_staging AS
SELECT * 
FROM tw_mobilepayment_data;

SELECT * FROM tw_mobilepayment_data_staging;


ALTER TABLE tw_mobilepayment_data_staging
DROP COLUMN "gmv_by_agent",
DROP COLUMN "cross_border_remittance_amount",
DROP COLUMN "stored_value_received",
DROP COLUMN "stored_value_balance",
DROP COLUMN "agent_balance";

ALTER TABLE tw_mobilepayment_data_staging
DROP COLUMN "gmv_by_agent"

-- 調整data type
-- date
ALTER TABLE tw_mobilepayment_data_staging
ALTER COLUMN "Date" TYPE DATE
USING TO_DATE("Date", 'Mon-YYYY');

-- user number
ALTER TABLE tw_mobilepayment_data_staging
ALTER COLUMN "user_number" TYPE INTEGER
USING REPLACE("user_number", ',', '')::INTEGER;

-- gmv
-- 改掉欄位名稱中的括號與空格
SELECT gmv_by_agent
FROM tw_mobilepayment_data_staging;

ALTER TABLE tw_mobilepayment_data_staging
RENAME COLUMN "(cleaned)gmv_by_agent" TO gmv_by_agent;

ALTER TABLE tw_mobilepayment_data_staging
ALTER COLUMN gmv_by_agent TYPE BIGINT
USING REPLACE(gmv_by_agent, ',', '')::BIGINT;

-- cross_border_remittance_amount
ALTER TABLE tw_mobilepayment_data_staging
RENAME COLUMN "(cleaned)cross_border_remittance_amount" TO "cross_border_remittance_amount";

ALTER TABLE tw_mobilepayment_data_staging
ALTER COLUMN cross_border_remittance_amount TYPE BIGINT
USING REPLACE(cross_border_remittance_amount,',','')::BIGINT;

-- stored_value_received
ALTER TABLE tw_mobilepayment_data_staging
RENAME COLUMN "(cleaned)stored_value_received" TO "stored_value_received";

ALTER TABLE tw_mobilepayment_data_staging
ALTER COLUMN stored_value_received TYPE BIGINT
USING REPLACE(stored_value_received,',','')::BIGINT;

-- stored_value_balance
ALTER TABLE tw_mobilepayment_data_staging
RENAME COLUMN "(cleaned)stored_value_balance" TO "stored_value_balance";

ALTER TABLE tw_mobilepayment_data_staging
ALTER COLUMN stored_value_balance TYPE BIGINT
USING NULLIF(REPLACE(stored_value_balance, ',', ''), '#VALUE!')::BIGINT;


-- agent_balance
ALTER TABLE tw_mobilepayment_data_staging
RENAME COLUMN "(cleaned)agent_balance" TO "agent_balance";

ALTER TABLE tw_mobilepayment_data_staging
ALTER COLUMN agent_balance TYPE BIGINT
USING NULLIF(REPLACE(agent_balance, ',', ''), '#VALUE!')::BIGINT;


-- 補值語法
UPDATE tw_mobilepayment_data_staging
SET stored_value_balance = 181440000
WHERE stored_value_balance IS NULL;

UPDATE tw_mobilepayment_data_staging
SET total_balance = 647607000
WHERE total_balance = '#VALUE!';

-- 增加MoM欄位
-- 計算MoM
WITH monthly_gmv AS (
  SELECT
    DATE_TRUNC('month', "Date") AS month,
    org_name,
    SUM(gmv_by_agent) AS total_gmv
  FROM tw_mobilepayment_data_staging
  GROUP BY 1, 2
)
SELECT
  month,
  org_name,
  total_gmv,
  LAG(total_gmv) OVER (PARTITION BY org_name ORDER BY month) AS last_month_gmv,
  ROUND(
    (total_gmv - LAG(total_gmv) OVER (PARTITION BY org_name ORDER BY month)) * 100.0
    / NULLIF(LAG(total_gmv) OVER (PARTITION BY org_name ORDER BY month), 0),
    2
  ) AS mom_growth_percent
FROM monthly_gmv
ORDER BY org_name, month;	

-- 先新增一個欄位 gmv_growth_mom
ALTER TABLE tw_mobilepayment_data_staging
ADD COLUMN gmv_growth_mom NUMERIC(10,2);

-- 加到表裡面
WITH monthly_gmv AS (
  SELECT
    DATE_TRUNC('month', "Date") AS month,
    org_name,
    SUM(gmv_by_agent) AS total_gmv
  FROM tw_mobilepayment_data_staging
  GROUP BY 1, 2
),
gmv_growth_calc AS (
  SELECT
    month,
    org_name,
    ROUND(
      (total_gmv - LAG(total_gmv) OVER (PARTITION BY org_name ORDER BY month)) * 100.0
      / NULLIF(LAG(total_gmv) OVER (PARTITION BY org_name ORDER BY month), 0),
      2
    ) AS mom_growth_percent
  FROM monthly_gmv
)
UPDATE tw_mobilepayment_data_staging AS target
SET gmv_growth_mom = gmv_growth_calc.mom_growth_percent
FROM gmv_growth_calc
WHERE 
  DATE_TRUNC('month', target."Date") = gmv_growth_calc.month
  AND target.org_name = gmv_growth_calc.org_name;

	
-- 更新錯誤公司名
UPDATE tw_mobilepayment_data_staging
SET org_name = 'Bank of Taiwan'
WHERE user_number = 6749 AND gmv_by_agent = 5775000;

SELECT * 
FROM tw_mobilepayment_data_staging
ORDER BY "Date";

-- 使用者數（GMV）
-- 建立欄位儲存數值
ALTER TABLE tw_mobilepayment_data_staging
ADD COLUMN last_month_gmv NUMERIC,
ADD COLUMN mom_growth_percent NUMERIC;

-- 建立gmv相關指標
WITH monthly_gmv AS (
  SELECT
    DATE_TRUNC('month', "Date") AS month,
    org_name,
    SUM(gmv_by_agent) AS total_gmv
  FROM tw_mobilepayment_data_staging
  GROUP BY 1, 2
),
gmv_with_mom AS (
  SELECT
    month,
    org_name,
    total_gmv,
    LAG(total_gmv) OVER (PARTITION BY org_name ORDER BY month) AS last_month_gmv,
    ROUND(
      (total_gmv - LAG(total_gmv) OVER (PARTITION BY org_name ORDER BY month)) * 100.0 /
      NULLIF(LAG(total_gmv) OVER (PARTITION BY org_name ORDER BY month), 0),
      2
    ) AS mom_growth_percent
  FROM monthly_gmv
)
UPDATE tw_mobilepayment_data_staging AS t
SET
  last_month_gmv = g.last_month_gmv,
  mom_growth_percent = g.mom_growth_percent
FROM gmv_with_mom g
WHERE DATE_TRUNC('month', t."Date") = g.month
  AND t.org_name = g.org_name;

 -- 驗證
SELECT
  "Date", org_name, gmv_by_agent, last_month_gmv, mom_growth_percent
FROM tw_mobilepayment_data_staging
ORDER BY org_name, "Date"
LIMIT 20;

-- 計算MoM user
-- 建立欄位
ALTER TABLE tw_mobilepayment_data_staging
ADD COLUMN last_month_user NUMERIC,
ADD COLUMN mom_user_growth_percent NUMERIC;

-- 計算數值並且匯入回表格
WITH user_with_mom AS (
  SELECT
    ctid,
    org_name,
    DATE_TRUNC('month', "Date") AS month,
    user_number,
    LAG(user_number) OVER (PARTITION BY org_name ORDER BY DATE_TRUNC('month', "Date")) AS last_month_user,
    ROUND(
      (user_number - LAG(user_number) OVER (PARTITION BY org_name ORDER BY DATE_TRUNC('month', "Date"))) * 100.0 /
      NULLIF(LAG(user_number) OVER (PARTITION BY org_name ORDER BY DATE_TRUNC('month', "Date")), 0),
      2
    ) AS mom_user_growth_percent
  FROM tw_mobilepayment_data_staging
)
UPDATE tw_mobilepayment_data_staging AS t
SET
  last_month_user = g.last_month_user,
  mom_user_growth_percent = g.mom_user_growth_percent
FROM user_with_mom g
WHERE t.ctid = g.ctid;

-- 驗證
SELECT
  "Date", org_name, user_number, last_month_user, mom_user_growth_percent
FROM tw_mobilepayment_data_staging
ORDER BY org_name, "Date"
LIMIT 20;

-- user market share
-- 建立欄位
ALTER TABLE tw_mobilepayment_data_staging
ADD COLUMN market_share_user NUMERIC;

-- 計算數值
WITH total_user_per_month AS (
  SELECT
    DATE_TRUNC('month', "Date") AS month,
    SUM(user_number) AS total_user
  FROM tw_mobilepayment_data_staging
  GROUP BY 1
)
UPDATE tw_mobilepayment_data_staging AS t
SET market_share_user = ROUND(t.user_number * 1.0 / tm.total_user, 4)
FROM total_user_per_month tm
WHERE DATE_TRUNC('month', t."Date") = tm.month;

-- 驗證
SELECT
  "Date", org_name, user_number, market_share_user
FROM tw_mobilepayment_data_staging
ORDER BY DATE_TRUNC('month', "Date"), market_share_user DESC;

-- GMV market share
-- add column
ALTER TABLE tw_mobilepayment_data_staging
ADD COLUMN gmv_market_share NUMERIC;

-- input data
WITH total_gmv_market_share AS (
  SELECT 
    DATE_TRUNC('month',"Date") AS month,
    SUM(gmv_by_agent) AS total_gmv
  FROM tw_mobilepayment_data_staging
  GROUP BY 1
)
UPDATE tw_mobilepayment_data_staging AS t
SET gmv_market_share = ROUND(t.gmv_by_agent * 1.0 / tm.total_gmv, 4)
FROM total_gmv_market_share tm
WHERE DATE_TRUNC('month', t."Date") = tm.month;

-- validation
SELECT 
	"Date",
	org_name,
	gmv_market_share
FROM tw_mobilepayment_data_staging
ORDER BY "Date" DESC,gmv_market_share DESC
LIMIT 20;

-- Cross-border
-- ADD column
ALTER TABLE tw_mobilepayment_data_staging
ADD COLUMN cross_border_amount_market_share NUMERIC;

SELECT * FROM tw_mobilepayment_data_staging
ORDER BY "Date";

-- input data
WITH total_cross_border_amount_market_share AS(
SELECT
	DATE_TRUNC('month',"Date") AS month,
	SUM(cross_border_remittance_amount) AS total_cross_border_remittance_amount
FROM tw_mobilepayment_data_staging
GROUP BY 1
)
UPDATE tw_mobilepayment_data_staging AS t
SET cross_border_amount_market_share = 
	ROUND(t.cross_border_remittance_amount*1.0/tm.total_cross_border_remittance_amount,4)
FROM total_cross_border_amount_market_share tm
WHERE DATE_TRUNC('month',t."Date") = tm.month;

-- validation
SELECT 
	org_name,
	"Date",
	cross_border_amount_market_share
FROM tw_mobilepayment_data_staging
ORDER BY "Date" DESC, cross_border_amount_market_share DESC
LIMIT 20;


-- gmv_per_person
SELECT * FROM tw_mobilepayment_data_staging
ORDER BY "Date";

-- Add column
ALTER TABLE tw_mobilepayment_data_staging
ADD COLUMN GMV_per_user NUMERIC;

-- input data
UPDATE tw_mobilepayment_data_staging
SET GMV_per_user = ROUND(
	CASE 
		WHEN user_number = 0 THEN NULL
		ELSE gmv_by_agent*1.0/user_number
	END,4
);

-- Validation
SELECT 
	"Date",
	org_name,
	user_number,
	gmv_by_agent,
	GMV_per_user
FROM tw_mobilepayment_data_staging
ORDER BY "Date" DESC, GMV_per_user DESC
LIMIT 20;

-- Ranking gmve
-- Add column
ALTER TABLE tw_mobilepayment_data_staging
ADD COLUMN gmv_ranking NUMERIC;

-- input data
WITH gmv_ranked AS (
  SELECT
    ctid,  -- 或是主鍵 id，代表每筆資料
    RANK() OVER (
      PARTITION BY DATE_TRUNC('month', "Date") 
      ORDER BY gmv_by_agent DESC
    ) AS ranking_gmv
  FROM tw_mobilepayment_data_staging
)
UPDATE tw_mobilepayment_data_staging AS t
SET gmv_ranking = r.ranking_gmv
FROM gmv_ranked r
WHERE t.ctid = r.ctid;

-- validation
SELECT
	"Date",
	org_name,
	gmv_by_agent,
	gmv_ranking
FROM tw_mobilepayment_data_staging
ORDER BY "Date" DESC, gmv_ranking
LIMIT 40;

-- ranking user
-- Add column
ALTER TABLE tw_mobilepayment_data_staging
ADD COLUMN user_ranking NUMERIC;

-- input data
WITH user_ranked AS (
	SELECT
		ctid,
		DENSE_RANK() OVER(PARTITION BY DATE_TRUNC('month',"Date") ORDER BY user_number DESC) AS user_ranking
	FROM tw_mobilepayment_data_staging
)
UPDATE tw_mobilepayment_data_staging
SET user_ranking = user_ranked.user_ranking
FROM user_ranked
WHERE tw_mobilepayment_data_staging.ctid = user_ranked.ctid;

-- validation
SELECT 
	org_name,
	"Date",
	user_number,
	user_ranking
FROM tw_mobilepayment_data_staging
ORDER BY "Date" DESC, user_ranking
LIMIT 40;

-- is_cross_border?
ALTER TABLE tw_mobilepayment_data_staging
ADD COLUMN "is_cross_border?" NUMERIC;

-- 先找出哪些公司有做過跨境交易(ever)
SELECT DISTINCT(org_name)
FROM tw_mobilepayment_data_staging
WHERE cross_border_remittance_amount > 0;

-- input data
UPDATE tw_mobilepayment_data_staging
SET "is_cross_border?" = 
	CASE WHEN cross_border_remittance_amount >0 THEN 1 ELSE 0 END;

-- validation 
SELECT 
	org_name,
	cross_border_remittance_amount,
	"is_cross_border?"
FROM tw_mobilepayment_data_staging;


ALTER TABLE tw_mobilepayment_data_staging
RENAME COLUMN "is_cross_border?" TO is_cross_border;


-- 檢查資料完整性
-- Step1：遺漏值檢查（Missing / NULL）
SELECT 
	COUNT(*) AS total_rows,
	COUNT(*) FILTER(WHERE user_number IS NULL) AS miss_user_numer,
	COUNT(*) FILTER(WHERE org_name IS NULL) AS miss_org_name,
	COUNT(*) FILTER(WHERE gmv_by_agent IS NULL) AS miss_gmv_by_agent,
	COUNT(*) FILTER(WHERE cross_border_remittance_amount IS NULL) AS miss_cross_border_remittance_amount,
	COUNT(*) FILTER(WHERE stored_value_balance IS NULL) AS miss_stored_value_balance,
	COUNT(*) FILTER(WHERE agent_balance IS NULL) AS miss_agent_balance,
	COUNT(*) FILTER(WHERE total_balance IS NULL) AS miss_total_balance,
	COUNT(*) FILTER(WHERE total_balance IS NULL) AS miss_total_balance
FROM tw_mobilepayment_data_staging;

-- Step2：極端值檢查（Outlier）
-- GMV 是否過高或過低
SELECT * FROM tw_mobilepayment_data_staging;

SELECT
  DATE_TRUNC('month', "Date") AS month,
  MAX(gmv_by_agent) AS max_gmv,
  MIN(gmv_by_agent) AS min_gmv
FROM tw_mobilepayment_data_staging
GROUP BY DATE_TRUNC('month', "Date")
ORDER BY month DESC;

-- user 是否過高或過低
SELECT 
	COUNT(*) FILTER(WHERE user_number < 0) AS weird_user_number
FROM tw_mobilepayment_data_staging;

-- Step3：重複值檢查（Duplicate）
-- 檢查是否有重複值
WITH duplicate_cte AS(
	SELECT *,
	ROW_NUMBER() OVER(
	PARTITION BY "Date","user_number","org_name","gmv_by_agent","cross_border_remittance_amount","stored_value_balance","agent_balance","total_balance") AS row_num
	FROM tw_mobilepayment_data_staging)
SELECT *
FROM duplicate_cte
WHERE row_num > 1;

-- 檢查每個月是否同一家公司都只有一個數據
SELECT 
  DATE_TRUNC('month', "Date") AS month,
  org_name,
  COUNT(*) AS monthly_org_count
FROM tw_mobilepayment_data_staging
GROUP BY DATE_TRUNC('month', "Date"), org_name
HAVING COUNT(*) > 1
ORDER BY month;

-- Step4：邏輯異常檢查（Invalid Values）
-- user_number = 0 但 GMV > 0？
SELECT *
FROM tw_mobilepayment_data_staging
WHERE user_number = 0 AND gmv_by_agent > 0;

-- 跨境交易金額 > GMV？
SELECT * 
FROM tw_mobilepayment_data_staging
WHERE gmv_by_agent < cross_border_remittance_amount;
