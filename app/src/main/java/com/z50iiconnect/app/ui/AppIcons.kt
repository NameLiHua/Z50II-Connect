package com.z50iiconnect.app.ui

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.PathBuilder
import androidx.compose.ui.graphics.vector.path
import androidx.compose.ui.unit.dp

/**
 * Minimal local icon set: replaces material-icons-extended (9,800+ icons, ~14 MB of dex)
 * with only the ~30 icons this app actually uses. All icons are 24x24 vector paths.
 */
object AppIcons {
    private fun vector(name: String, block: ImageVector.Builder.() -> Unit): ImageVector =
        ImageVector.Builder(
            name = name,
            defaultWidth = 24.dp,
            defaultHeight = 24.dp,
            viewportWidth = 24f,
            viewportHeight = 24f,
        ).apply(block).build()

    private fun ImageVector.Builder.fill(block: PathBuilder.() -> Unit) {
        path(fill = SolidColor(Color.Black), pathBuilder = block)
    }

    private fun ImageVector.Builder.stroke(block: PathBuilder.() -> Unit) {
        path(
            fill = null,
            stroke = SolidColor(Color.Black),
            strokeLineWidth = 1.8f,
            strokeLineCap = StrokeCap.Round,
            strokeLineJoin = StrokeJoin.Round,
            pathBuilder = block,
        )
    }

    private fun PathBuilder.circle(cx: Float, cy: Float, r: Float) {
        moveTo(cx - r, cy)
        arcTo(r, r, 0f, true, true, cx + r, cy)
        arcTo(r, r, 0f, true, true, cx - r, cy)
        close()
    }

    private fun PathBuilder.roundRect(l: Float, t: Float, r: Float, b: Float, rad: Float) {
        moveTo(l + rad, t)
        lineTo(r - rad, t)
        quadTo(r, t, r, t + rad)
        lineTo(r, b - rad)
        quadTo(r, b, r - rad, b)
        lineTo(l + rad, b)
        quadTo(l, b, l, b - rad)
        lineTo(l, t + rad)
        quadTo(l, t, l + rad, t)
        close()
    }

    private fun PathBuilder.seg(x1: Float, y1: Float, x2: Float, y2: Float) {
        moveTo(x1, y1)
        lineTo(x2, y2)
    }

    val AddCircleOutline: ImageVector by lazy {
        vector("AddCircleOutline") {
            stroke {
                circle(12f, 12f, 9f)
                seg(12f, 8f, 12f, 16f)
                seg(8f, 12f, 16f, 12f)
            }
        }
    }

    val ArrowBack: ImageVector by lazy {
        vector("ArrowBack") {
            stroke {
                seg(19f, 12f, 5f, 12f)
                moveTo(11f, 6f); lineTo(5f, 12f); lineTo(11f, 18f)
            }
        }
    }

    val Bolt: ImageVector by lazy {
        vector("Bolt") {
            fill {
                moveTo(13f, 2f); lineTo(4f, 14f); lineTo(10.5f, 14f)
                lineTo(9f, 22f); lineTo(20f, 10f); lineTo(13.5f, 10f); close()
            }
        }
    }

    val BugReport: ImageVector by lazy {
        vector("BugReport") {
            stroke {
                circle(12f, 13f, 5.5f)
                seg(12f, 7.5f, 12f, 18.5f)
                seg(4f, 10f, 7.5f, 11.5f)
                seg(20f, 10f, 16.5f, 11.5f)
                seg(4f, 16f, 7.5f, 15f)
                seg(20f, 16f, 16.5f, 15f)
                moveTo(9f, 6.5f); lineTo(7.5f, 4.5f)
                moveTo(15f, 6.5f); lineTo(16.5f, 4.5f)
            }
        }
    }

    val Build: ImageVector by lazy {
        vector("Build") {
            stroke {
                moveTo(5f, 19f); lineTo(14f, 10f)
                moveTo(13f, 6f)
                quadTo(16f, 3f, 20f, 6f)
                lineTo(17f, 8f); lineTo(17f, 10f); lineTo(15f, 11f); lineTo(13f, 11f)
                quadTo(12.8f, 8.5f, 13f, 6f)
                close()
            }
        }
    }

    val Cached: ImageVector by lazy {
        vector("Cached") {
            stroke {
                moveTo(5f, 12f)
                quadTo(5f, 7f, 10f, 5.5f)
                quadTo(14f, 4.5f, 17.5f, 7f)
                moveTo(18f, 4f); lineTo(18f, 7.5f); lineTo(14.5f, 7.5f)
                moveTo(19f, 12f)
                quadTo(19f, 17f, 14f, 18.5f)
                quadTo(10f, 19.5f, 6.5f, 17f)
                moveTo(6f, 20f); lineTo(6f, 16.5f); lineTo(9.5f, 16.5f)
            }
        }
    }

    val CheckCircle: ImageVector by lazy {
        vector("CheckCircle") {
            stroke {
                circle(12f, 12f, 9f)
                moveTo(8f, 12.5f); lineTo(10.8f, 15.2f); lineTo(16.2f, 9.4f)
            }
        }
    }

    val Close: ImageVector by lazy {
        vector("Close") {
            stroke {
                seg(6f, 6f, 18f, 18f)
                seg(18f, 6f, 6f, 18f)
            }
        }
    }

    val CloudDownload: ImageVector by lazy {
        vector("CloudDownload") {
            stroke {
                moveTo(7f, 18f)
                quadTo(3.5f, 18f, 3.5f, 14.5f)
                quadTo(3.5f, 11.5f, 7f, 11f)
                quadTo(7.5f, 6.5f, 12f, 6.5f)
                quadTo(16f, 6.5f, 17f, 10.5f)
                quadTo(20.5f, 10.8f, 20.5f, 14.2f)
                quadTo(20.5f, 18f, 17f, 18f)
                moveTo(12f, 12f); lineTo(12f, 19f)
                moveTo(9f, 16f); lineTo(12f, 19f); lineTo(15f, 16f)
            }
        }
    }

    val ContentCopy: ImageVector by lazy {
        vector("ContentCopy") {
            stroke {
                roundRect(8f, 8f, 20f, 20f, 2f)
                moveTo(6f, 16f); lineTo(4.5f, 16f)
                quadTo(4f, 16f, 4f, 15.5f)
                lineTo(4f, 4.5f); quadTo(4f, 4f, 4.5f, 4f)
                lineTo(15.5f, 4f); quadTo(16f, 4f, 16f, 4.5f)
                lineTo(16f, 6f)
            }
        }
    }

    val DarkMode: ImageVector by lazy {
        vector("DarkMode") {
            fill {
                moveTo(20f, 14.5f)
                quadTo(14f, 16.5f, 10.5f, 12f)
                quadTo(7.5f, 8.5f, 9.5f, 4f)
                quadTo(4f, 5.5f, 4f, 11.5f)
                quadTo(4f, 19f, 11.5f, 19f)
                quadTo(16.5f, 19f, 20f, 14.5f)
                close()
            }
        }
    }

    val Delete: ImageVector by lazy {
        vector("Delete") {
            stroke {
                seg(4f, 7f, 20f, 7f)
                moveTo(9f, 7f); lineTo(9f, 5f); lineTo(15f, 5f); lineTo(15f, 7f)
                moveTo(6.5f, 7f); lineTo(7.5f, 20f); lineTo(16.5f, 20f); lineTo(17.5f, 7f)
                seg(10f, 10.5f, 10f, 16.5f)
                seg(14f, 10.5f, 14f, 16.5f)
            }
        }
    }

    val Download: ImageVector by lazy {
        vector("Download") {
            stroke {
                seg(12f, 4f, 12f, 16f)
                moveTo(7f, 11.5f); lineTo(12f, 16.5f); lineTo(17f, 11.5f)
                seg(5f, 20f, 19f, 20f)
            }
        }
    }

    val Error: ImageVector by lazy {
        vector("Error") {
            stroke {
                circle(12f, 12f, 9f)
                seg(12f, 7f, 12f, 13f)
            }
            fill { circle(12f, 16.5f, 1.1f) }
        }
    }

    val ExpandLess: ImageVector by lazy {
        vector("ExpandLess") {
            stroke { moveTo(7f, 14.5f); lineTo(12f, 9.5f); lineTo(17f, 14.5f) }
        }
    }

    val ExpandMore: ImageVector by lazy {
        vector("ExpandMore") {
            stroke { moveTo(7f, 9.5f); lineTo(12f, 14.5f); lineTo(17f, 9.5f) }
        }
    }

    val Info: ImageVector by lazy {
        vector("Info") {
            stroke {
                circle(12f, 12f, 9f)
                seg(12f, 11f, 12f, 16.5f)
            }
            fill { circle(12f, 7.7f, 1.1f) }
        }
    }

    val LightMode: ImageVector by lazy {
        vector("LightMode") {
            stroke {
                circle(12f, 12f, 4f)
                seg(12f, 2.5f, 12f, 5f)
                seg(12f, 19f, 12f, 21.5f)
                seg(2.5f, 12f, 5f, 12f)
                seg(19f, 12f, 21.5f, 12f)
                seg(5.3f, 5.3f, 7f, 7f)
                seg(17f, 17f, 18.7f, 18.7f)
                seg(18.7f, 5.3f, 17f, 7f)
                seg(7f, 17f, 5.3f, 18.7f)
            }
        }
    }

    val Lock: ImageVector by lazy {
        vector("Lock") {
            stroke {
                moveTo(7f, 11f); lineTo(7f, 8f)
                arcTo(5f, 5f, 0f, false, true, 17f, 8f)
                lineTo(17f, 11f)
            }
            fill { roundRect(5f, 10.5f, 19f, 21f, 2.5f) }
        }
    }

    val Movie: ImageVector by lazy {
        vector("Movie") {
            stroke {
                roundRect(3f, 5f, 21f, 19f, 2.5f)
                seg(7f, 5f, 7f, 19f)
                seg(17f, 5f, 17f, 19f)
            }
            fill { moveTo(10f, 9f); lineTo(15f, 12f); lineTo(10f, 15f); close() }
        }
    }

    val NetworkCheck: ImageVector by lazy {
        vector("NetworkCheck") {
            stroke {
                moveTo(3f, 9f)
                quadTo(12f, 1.5f, 21f, 9f)
                moveTo(6f, 12.5f)
                quadTo(12f, 7.5f, 18f, 12.5f)
                moveTo(9f, 16f)
                quadTo(12f, 13.5f, 15f, 16f)
            }
            fill { circle(12f, 19f, 1.5f) }
        }
    }

    val PhotoLibrary: ImageVector by lazy {
        vector("PhotoLibrary") {
            stroke {
                roundRect(7f, 4f, 21f, 17f, 2f)
                moveTo(4f, 7f); lineTo(3.5f, 7f); quadTo(3f, 7f, 3f, 7.5f)
                lineTo(3f, 19f); quadTo(3f, 20f, 4f, 20f); lineTo(15f, 20f)
                moveTo(7f, 14f); lineTo(11f, 10f); lineTo(14f, 13f); lineTo(16.5f, 11f); lineTo(21f, 15f)
            }
            fill { circle(9.3f, 8.2f, 1.1f) }
        }
    }

    val PlayArrow: ImageVector by lazy {
        vector("PlayArrow") {
            fill { moveTo(7f, 4.5f); lineTo(20f, 12f); lineTo(7f, 19.5f); close() }
        }
    }

    val Refresh: ImageVector by lazy {
        vector("Refresh") {
            stroke {
                moveTo(19.5f, 8f)
                quadTo(17.5f, 4.5f, 12f, 4.5f)
                quadTo(6f, 4.5f, 4.5f, 10f)
                quadTo(3.5f, 15f, 8f, 18.5f)
                quadTo(12.5f, 21f, 17f, 18f)
                moveTo(19.5f, 4f); lineTo(19.5f, 8f); lineTo(15.5f, 8f)
            }
        }
    }

    val Settings: ImageVector by lazy {
        vector("Settings") {
            stroke {
                circle(12f, 12f, 3.2f)
                circle(12f, 12f, 7.6f)
                seg(12f, 2.5f, 12f, 4.4f)
                seg(12f, 19.6f, 12f, 21.5f)
                seg(2.5f, 12f, 4.4f, 12f)
                seg(19.6f, 12f, 21.5f, 12f)
                seg(5.3f, 5.3f, 6.7f, 6.7f)
                seg(17.3f, 17.3f, 18.7f, 18.7f)
                seg(18.7f, 5.3f, 17.3f, 6.7f)
                seg(6.7f, 17.3f, 5.3f, 18.7f)
            }
        }
    }

    val Tune: ImageVector by lazy {
        vector("Tune") {
            stroke {
                seg(3f, 6f, 18f, 6f); circle(20f, 6f, 1.5f)
                seg(6f, 12f, 21f, 12f); circle(4f, 12f, 1.5f)
                seg(3f, 18f, 15f, 18f); circle(18f, 18f, 1.5f)
            }
        }
    }

    val VideoLibrary: ImageVector by lazy {
        vector("VideoLibrary") {
            stroke {
                roundRect(7f, 4f, 21f, 17f, 2f)
                moveTo(4f, 7f); lineTo(3.5f, 7f); quadTo(3f, 7f, 3f, 7.5f)
                lineTo(3f, 19f); quadTo(3f, 20f, 4f, 20f); lineTo(15f, 20f)
            }
            fill { moveTo(11f, 7.5f); lineTo(16.5f, 10.5f); lineTo(11f, 13.5f); close() }
        }
    }

    val Warning: ImageVector by lazy {
        vector("Warning") {
            stroke {
                moveTo(12f, 3.5f); lineTo(21.5f, 20f); lineTo(2.5f, 20f); close()
                seg(12f, 9f, 12f, 14.5f)
            }
            fill { circle(12f, 17.3f, 1.1f) }
        }
    }

    val Wifi: ImageVector by lazy {
        vector("Wifi") {
            stroke {
                moveTo(3f, 9f); quadTo(12f, 1.5f, 21f, 9f)
                moveTo(6.5f, 12.5f); quadTo(12f, 7.5f, 17.5f, 12.5f)
                moveTo(9.5f, 16f); quadTo(12f, 13.8f, 14.5f, 16f)
            }
            fill { circle(12f, 19f, 1.5f) }
        }
    }

    val WifiTethering: ImageVector by lazy {
        vector("WifiTethering") {
            fill { circle(12f, 12f, 2.2f) }
            stroke {
                moveTo(7.5f, 7.5f); quadTo(3.5f, 11.5f, 7.5f, 16.5f)
                moveTo(16.5f, 7.5f); quadTo(20.5f, 11.5f, 16.5f, 16.5f)
            }
        }
    }
}