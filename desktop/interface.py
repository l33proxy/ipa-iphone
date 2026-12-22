"""Shared native interface styles and small widget constructors."""
from PySide6.QtCore import Qt
from PySide6.QtGui import QColor, QIcon, QPainter, QPen, QPixmap
from PySide6.QtWidgets import QFrame, QLabel, QPushButton, QVBoxLayout


def theme(dark):
    page, panel, ink, muted, line, field, hover, accent = (
        ("#15222e", "#1e303d", "#eff7f8", "#a9bfc9", "#38505e", "#213644", "#2a4553", "#4dcab8")
        if dark else ("#edf2f3", "#ffffff", "#172b38", "#526873", "#d4dfe3", "#f4f7f8", "#e5eeef", "#006b65")
    )
    return f"""
QMainWindow, QWidget#workspace {{background:{page};color:{ink};}}
QWidget {{font-family:'Segoe UI';font-size:13px;color:{ink};}}
QFrame#rail {{background:#132635;border:0;}}
QFrame#panel, QFrame#toolbar, QFrame#footer {{background:{panel};border:1px solid {line};border-radius:13px;}}
QFrame#mapFrame {{background:{panel};border:1px solid {line};border-radius:10px;}}
QFrame#divider {{border:0;background:{line};max-height:1px;}}
QLabel#brand {{font-weight:750;font-size:21px;color:#f5ffff;}}
QLabel#railTag, QLabel#railDetail {{color:#9eb5c2;font-size:12px;}}
QLabel#railTitle {{color:#d9e9ee;font-weight:650;}}
QLabel#heading {{font-size:24px;font-weight:740;}}
QLabel#section {{font-size:15px;font-weight:700;}}
QLabel#muted, QLabel#detail {{color:{muted};}}
QLabel#mono {{font-family:'Cascadia Mono','Consolas';font-size:12px;color:{muted};}}
QLabel#badge {{color:{accent};background:{field};border:1px solid {line};border-radius:8px;padding:5px 9px;font-weight:650;}}
QLabel#credit {{background:{panel};border:1px solid {line};border-radius:7px;padding:3px 8px;color:{muted};font-size:10px;}}
QPushButton {{background:{panel};border:1px solid {line};border-radius:8px;padding:7px 13px;min-height:19px;font-weight:600;}}
QPushButton:hover {{background:{hover};}}
QPushButton:focus-visible {{border:2px solid {accent};}}
QPushButton:disabled {{color:{muted};background:{field};}}
QPushButton#primary {{background:#007e75;color:white;border:1px solid #007e75;font-weight:740;}}
QPushButton#primary:hover {{background:#00665e;}}
QPushButton#primary:disabled {{background:{field};color:{muted};border-color:{line};}}
QPushButton#danger {{color:#c55537;}}
QPushButton#nav {{color:#b8ccd6;background:transparent;border:0;text-align:left;padding:10px 11px;font-size:14px;}}
QPushButton#nav:hover {{background:#243b4b;color:#f4ffff;}}
QPushButton#nav:checked {{background:#24494f;color:#f4ffff;}}
QPushButton#segment:checked {{background:{hover};color:{accent};border-color:{accent};}}
QPushButton#mapButton {{min-width:30px;min-height:26px;padding:4px 8px;font-weight:700;}}
QLineEdit,QComboBox,QDoubleSpinBox {{background:{field};border:1px solid {line};border-radius:8px;padding:8px;color:{ink};min-height:19px;selection-background-color:#008d81;}}
QLineEdit:focus,QComboBox:focus,QDoubleSpinBox:focus {{border-color:{accent};}}
QComboBox QAbstractItemView {{background:{panel};color:{ink};selection-background-color:#007e75;}}
QListWidget {{border:1px solid {line};border-radius:8px;background:{field};padding:3px;}}
QListWidget::item {{min-height:31px;padding:3px 6px;border-radius:5px;}}
QListWidget::item:selected {{background:#007e75;color:white;}}
QListWidget::item:hover:!selected {{background:{hover};}}
QProgressBar {{border:0;background:{field};border-radius:4px;max-height:8px;}}
QProgressBar::chunk {{background:#17a393;border-radius:4px;}}
QScrollArea {{border:0;background:transparent;}}
QScrollArea > QWidget > QWidget {{background:transparent;}}
QDialog,QMessageBox {{background:{panel};}}
"""


def label(text="", kind="", wrap=False):
    item = QLabel(text)
    item.setTextFormat(Qt.TextFormat.PlainText)
    if kind:
        item.setObjectName(kind)
    if wrap:
        item.setWordWrap(True)
    return item


def button(text, action, role=""):
    item = QPushButton(text)
    item.setCursor(Qt.CursorShape.PointingHandCursor)
    if role:
        item.setObjectName(role)
    item.clicked.connect(action)
    return item


def panel(name="panel", margins=(16, 16, 16, 16), spacing=10):
    frame = QFrame()
    frame.setObjectName(name)
    layout = QVBoxLayout(frame)
    layout.setContentsMargins(*margins)
    layout.setSpacing(spacing)
    return frame, layout


def divider():
    frame = QFrame()
    frame.setObjectName("divider")
    frame.setFixedHeight(1)
    return frame


def nav_icon(kind):
    pixmap = QPixmap(20, 20)
    pixmap.fill(Qt.GlobalColor.transparent)
    painter = QPainter(pixmap)
    painter.setRenderHint(QPainter.RenderHint.Antialiasing)
    painter.setPen(QPen(QColor("#b7cfd8"), 1.55, Qt.PenStyle.SolidLine, Qt.PenCapStyle.RoundCap))
    if kind == "Map":
        for ends in [(3, 5, 8, 3), (8, 3, 13, 5), (13, 5, 17, 3), (17, 3, 17, 15), (17, 15, 13, 17),
                     (13, 17, 8, 15), (8, 15, 3, 17), (3, 17, 3, 5), (8, 3, 8, 15), (13, 5, 13, 17)]:
            painter.drawLine(*ends)
    elif kind == "Routes":
        painter.drawEllipse(2, 12, 5, 5)
        painter.drawEllipse(13, 2, 5, 5)
        painter.drawLine(7, 14, 12, 14)
        painter.drawLine(12, 14, 12, 5)
    elif kind == "Connection":
        painter.drawRoundedRect(5, 2, 10, 16, 2, 2)
        painter.drawLine(8, 15, 12, 15)
    else:
        for y, x in ((5, 7), (10, 13), (15, 8)):
            painter.drawLine(3, y, 17, y)
            painter.setBrush(QColor("#223a49"))
            painter.drawEllipse(x - 2, y - 2, 4, 4)
    painter.end()
    return QIcon(pixmap)
