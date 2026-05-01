select
    coin_id,
    snapshot_date,
    count(*) as row_count
from {{ ref('gold_coin_daily_performance') }}
group by 1, 2
having count(*) > 1
