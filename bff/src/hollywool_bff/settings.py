"""Runtime settings. Every value comes from the environment (prefix HW_); defaults are for a local stand only."""

from functools import lru_cache

from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_prefix="HW_", env_file=None)

    database_url: str = "postgresql://hw:hw@localhost:5432/hw"
    valkey_url: str = "valkey://localhost:6379/0"
    # Seconds a cached product card or list stays in Valkey.
    cache_ttl_product: int = 60
    cache_ttl_list: int = 30
    min_supported_version: str = "0.1.0"
    latest_version: str = "0.1.0"
    # Stock quantity is shown only when it is at or below this number (business rule).
    low_stock_threshold: int = 5
    db_pool_min: int = 1
    db_pool_max: int = 10


@lru_cache
def get_settings() -> Settings:
    return Settings()
