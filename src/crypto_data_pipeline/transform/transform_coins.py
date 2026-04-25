from crypto_data_pipeline.transform.models import Coin


def parse_coins(data: list[dict]) -> tuple[list[Coin], list[str]]:
    valid_coins = []
    errors = []

    for item in data:
        try:
            coin = Coin(**item)
            valid_coins.append(coin)
        except Exception as e:
            errors.append(str(e))

    return valid_coins, errors
