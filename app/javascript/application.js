import "@hotwired/turbo-rails"
import { Application } from "@hotwired/stimulus"
import DashboardController from "./controllers/dashboard_controller"
import FreshnessController from "./controllers/freshness_controller"
import HistoryChartController from "./controllers/history_chart_controller"
import RowFlashController from "./controllers/row_flash_controller"
import SubscribeController from "./controllers/subscribe_controller"
import ThemeController from "./controllers/theme_controller"
import ReloadController from "./controllers/reload_controller"

const application = Application.start()
application.register("dashboard", DashboardController)
application.register("freshness", FreshnessController)
application.register("history-chart", HistoryChartController)
application.register("row-flash", RowFlashController)
application.register("subscribe", SubscribeController)
application.register("theme", ThemeController)
application.register("reload", ReloadController)
