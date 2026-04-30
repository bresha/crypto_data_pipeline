select
    coin_id,
    cast(last_updated_at as date) as snapshot_date,
    count(*) as row_count
from {{ ref('silver_coins') }}
group by 1, 2
having count(*) > 1
