{{ config(
    materialized='incremental',
    incremental_strategy='merge',
    unique_key=['coin_id', 'snapshot_date'],
    on_schema_change='append_new_columns',
    alias='silver_coins',
    views_enabled=false
) }}

{% set backfill_start_date = var('backfill_start_date', none) %}
{% set backfill_end_date = var('backfill_end_date', none) %}
{% set lookback_days = var('lookback_days', 2) %}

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

filtered_bronze as (
    select *
    from bronze
    where coin_id is not null
      and last_updated_at is not null

    {% if backfill_start_date and backfill_end_date %}
      and cast(last_updated_at as date)
        between date '{{ backfill_start_date }}' and date '{{ backfill_end_date }}'
    {% elif backfill_start_date %}
      and cast(last_updated_at as date) >= date '{{ backfill_start_date }}'
    {% elif backfill_end_date %}
      and cast(last_updated_at as date) <= date '{{ backfill_end_date }}'
    {% else %}
      and last_updated_at >= cast(current_timestamp - interval '{{ lookback_days }}' day as timestamp(6))
    {% endif %}
),

deduplicated as (
    select
        *,
        row_number() over (
            partition by coin_id, cast(last_updated_at as date)
            order by last_updated_at desc
        ) as row_num
    from filtered_bronze
),

final as (
    select
        coin_id,
        cast(last_updated_at as date) as snapshot_date,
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
