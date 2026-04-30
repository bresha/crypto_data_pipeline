from datetime import datetime

from pydantic import BaseModel, ConfigDict, Field


class Coin(BaseModel):
    id: str = Field(..., description="Unique identifier for the coin")
    symbol: str = Field(..., description="Symbol of the coin")
    name: str = Field(..., description="Name of the coin")
    price_usd: float = Field(..., alias="current_price", description="Current price of the coin")
    market_cap: float = Field(..., description="Market capitalization of the coin")
    volume_24h: float = Field(..., alias="total_volume", description="Total trading volume of the coin")
    price_change_24h: float = Field(
        ..., description="Price change of the coin in the last 24 hours"
    )
    price_change_percentage_24h: float = Field(
        ..., description="Price change percentage of the coin in the last 24 hours"
    )
    last_updated: datetime = Field(..., description="Last updated timestamp for the coin data")

    model_config = ConfigDict(populate_by_name=True, extra="ignore")
