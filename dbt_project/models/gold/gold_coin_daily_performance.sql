{{ config(
    materialized='incremental',
    incremental_strategy='merge',
    unique_key=['coin_id', 'snapshot_date'],
    on_schema_change='append_new_columns',
    alias='gold_coin_daily_performance',
    views_enabled=false
) }}

{% set backfill_start_date = var('backfill_start_date', none) %}
{% set backfill_end_date = var('backfill_end_date', none) %}
{% set lookback_days = var('lookback_days', 2) %}

with silver as (
    select *
    from {{ ref('silver_coins') }}
),

filtered_silver as (
    select *
    from silver
    where 1 = 1

    {% if backfill_start_date and backfill_end_date %}
      and snapshot_date between date '{{ backfill_start_date }}' and date '{{ backfill_end_date }}'
    {% elif backfill_start_date %}
      and snapshot_date >= date '{{ backfill_start_date }}'
    {% elif backfill_end_date %}
      and snapshot_date <= date '{{ backfill_end_date }}'
    {% elif is_incremental() %}
      and snapshot_date >= current_date - interval '{{ lookback_days }}' day
    {% endif %}
),

ranked as (
    select
        coin_id,
        snapshot_date,
        symbol,
        coin_name,
        price_usd,
        market_cap_usd,
        volume_24h_usd,
        price_change_24h_usd,
        price_change_percentage_24h,
        last_updated_at,
        silver_loaded_at,
        rank() over (partition by snapshot_date order by market_cap_usd desc nulls last) as market_cap_rank,
        rank() over (partition by snapshot_date order by volume_24h_usd desc nulls last) as volume_rank,
        rank() over (
            partition by snapshot_date
            order by price_change_percentage_24h desc nulls last
        ) as price_change_rank,
        sum(market_cap_usd) over (partition by snapshot_date) as daily_market_cap_usd,
        sum(volume_24h_usd) over (partition by snapshot_date) as daily_volume_24h_usd
    from filtered_silver
),

final as (
    select
        coin_id,
        snapshot_date,
        symbol,
        coin_name,
        price_usd,
        market_cap_usd,
        volume_24h_usd,
        price_change_24h_usd,
        price_change_percentage_24h,
        market_cap_rank,
        volume_rank,
        price_change_rank,
        market_cap_usd / nullif(daily_market_cap_usd, 0) as market_cap_share,
        volume_24h_usd / nullif(daily_volume_24h_usd, 0) as volume_share,
        case
            when market_cap_usd >= 10000000000 then 'large_cap'
            when market_cap_usd >= 1000000000 then 'mid_cap'
            else 'small_cap'
        end as market_cap_tier,
        case
            when price_change_percentage_24h > 10 then 'strong_gainer'
            when price_change_percentage_24h > 0 then 'gainer'
            when price_change_percentage_24h > -10 then 'loser'
            else 'strong_loser'
        end as performance_bucket,
        market_cap_rank <= 10 as is_top_10_market_cap,
        last_updated_at,
        silver_loaded_at,
        cast(current_timestamp as timestamp(6)) as gold_loaded_at
    from ranked
)

select final.*
from final
