{{ config(
    materialized='incremental',
    alias='silver_coins',
    views_enabled=false
) }}

with bronze as (
    select
        nullif(trim(id), '') as coin_id,
        lower(nullif(trim(symbol), '')) as symbol,
        nullif(trim(name), '') as coin_name,
        cast(price_usd as double) as price_usd,
        cast(market_cap as double) as market_cap_usd,
        cast(volume_24h as double) as volume_24h_usd,
        cast(price_change_24h as double) as price_change_24h_usd,
        cast(price_change_percentage_24h as double) as price_change_percentage_24h,
        cast(last_updated as timestamp(6)) as last_updated_at
    from {{ source('coins', 'bronze_coins') }}
),

latest_source_day as (
    select max(cast(last_updated_at as date)) as source_day
    from bronze
    where last_updated_at is not null
),

daily_rows as (
    select *
    from bronze
    cross join latest_source_day
    where coin_id is not null
      and last_updated_at is not null
      and cast(last_updated_at as date) = source_day
),

deduplicated as (
    select
        *,
        row_number() over (
            partition by coin_id, cast(last_updated_at as date)
            order by last_updated_at desc
        ) as row_num
    from daily_rows
),

final as (
    select
        coin_id,
        symbol,
        coin_name,
        price_usd,
        market_cap_usd,
        volume_24h_usd,
        price_change_24h_usd,
        price_change_percentage_24h,
        last_updated_at,
        cast(current_timestamp as timestamp(6)) as silver_loaded_at
    from deduplicated
    where row_num = 1
)

select final.*
from final

{% if is_incremental() %}
where not exists (
    select 1
    from {{ this }} existing
    where existing.coin_id = final.coin_id
      and cast(existing.last_updated_at as date) = cast(final.last_updated_at as date)
)
{% endif %}
