select
    coin_id,
    snapshot_date,
    count(*) as row_count
from {{ ref('silver_coins') }}
group by 1, 2
having count(*) > 1
