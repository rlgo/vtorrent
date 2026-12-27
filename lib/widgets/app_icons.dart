import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// Central icon set for vTorrent, backed by Lucide (regular 400 weight).
///
/// All UI code should reference icons through this class instead of
/// `Icons.*` or `LucideIcons.*` directly so the set can be swapped in one place.
abstract final class AppIcons {
  /// Icons.add_rounded
  static const IconData add = LucideIcons.plus;
  /// Icons.add_box_outlined
  static const IconData addBox = LucideIcons.squarePlus;
  /// Icons.add_circle_outline_rounded
  static const IconData addCircleOutline = LucideIcons.circlePlus;
  /// Icons.add_link_rounded
  static const IconData addLink = LucideIcons.link;
  /// Icons.arrow_downward_rounded
  static const IconData arrowDownward = LucideIcons.arrowDown;
  /// Icons.arrow_forward_rounded
  static const IconData arrowForward = LucideIcons.arrowRight;
  /// Icons.arrow_upward_rounded
  static const IconData arrowUpward = LucideIcons.arrowUp;
  /// Icons.attach_file_rounded
  static const IconData attachFile = LucideIcons.paperclip;
  /// Icons.auto_awesome_motion_outlined, Icons.auto_awesome_motion_rounded
  static const IconData autoAwesomeMotion = LucideIcons.layers2;
  /// Icons.block_rounded
  static const IconData block = LucideIcons.ban;
  /// Icons.bolt_rounded
  static const IconData bolt = LucideIcons.zap;
  /// Icons.cell_tower_rounded
  static const IconData cellTower = LucideIcons.radioTower;
  /// Icons.check_rounded
  static const IconData check = LucideIcons.check;
  /// Icons.check_box_rounded
  static const IconData checkBox = LucideIcons.squareCheck;
  /// Icons.check_box_outline_blank_rounded
  static const IconData checkBoxOutlineBlank = LucideIcons.square;
  /// Icons.check_circle_rounded
  static const IconData checkCircle = LucideIcons.circleCheck;
  /// Icons.check_circle_outline_rounded
  static const IconData checkCircleOutline = LucideIcons.circleCheck;
  /// Icons.chevron_right_rounded
  static const IconData chevronRight = LucideIcons.chevronRight;
  /// Icons.circle
  static const IconData circle = LucideIcons.circle;
  /// Icons.circle_outlined
  static const IconData circleOutlined = LucideIcons.circle;
  /// Icons.close, Icons.close_rounded
  static const IconData close = LucideIcons.x;
  /// Icons.cloud_outlined
  static const IconData cloud = LucideIcons.cloud;
  /// Icons.cloud_download_outlined
  static const IconData cloudDownload = LucideIcons.cloudDownload;
  /// Icons.comment_outlined
  static const IconData comment = LucideIcons.messageSquare;
  /// Icons.content_copy_rounded
  static const IconData contentCopy = LucideIcons.copy;
  /// Icons.cookie_outlined
  static const IconData cookie = LucideIcons.cookie;
  /// Icons.copy_rounded
  static const IconData copy = LucideIcons.copy;
  /// Icons.copy_all_rounded
  static const IconData copyAll = LucideIcons.copy;
  /// Icons.create_new_folder_outlined
  static const IconData createNewFolder = LucideIcons.folderPlus;
  /// Icons.delete_outline_rounded
  static const IconData deleteOutline = LucideIcons.trash2;
  /// Icons.description_outlined
  static const IconData description = LucideIcons.fileText;
  /// Icons.devices_rounded
  static const IconData devices = LucideIcons.monitorSmartphone;
  /// Icons.dns_outlined
  static const IconData dns = LucideIcons.server;
  /// Icons.download_rounded
  static const IconData download = LucideIcons.download;
  /// Icons.drafts_outlined
  static const IconData drafts = LucideIcons.mailOpen;
  /// Icons.drive_file_move_outline
  static const IconData driveFileMove = LucideIcons.folderInput;
  /// Icons.drive_file_rename_outline_rounded
  static const IconData driveFileRenameOutline = LucideIcons.filePenLine;
  /// Icons.edit_outlined
  static const IconData edit = LucideIcons.pencil;
  /// Icons.email_outlined
  static const IconData email = LucideIcons.mail;
  /// Icons.error_rounded
  static const IconData error = LucideIcons.circleAlert;
  /// Icons.error_outline_rounded
  static const IconData errorOutline = LucideIcons.circleAlert;
  /// Icons.expand_less_rounded
  static const IconData expandLess = LucideIcons.chevronUp;
  /// Icons.expand_more_rounded
  static const IconData expandMore = LucideIcons.chevronDown;
  /// Icons.extension_outlined, Icons.extension_rounded
  static const IconData extension = LucideIcons.puzzle;
  /// Icons.extension_off_outlined
  static const IconData extensionOff = LucideIcons.puzzle;
  /// Icons.fact_check_outlined
  static const IconData factCheck = LucideIcons.listChecks;
  /// Icons.file_download_outlined
  static const IconData fileDownload = LucideIcons.fileDown;
  /// Icons.filter_alt_off_outlined
  static const IconData filterAltOff = LucideIcons.filterX;
  /// Icons.first_page_rounded
  static const IconData firstPage = LucideIcons.chevronsLeft;
  /// Icons.folder_outlined, Icons.folder_rounded
  static const IconData folder = LucideIcons.folder;
  /// Icons.folder_copy_outlined
  static const IconData folderCopy = LucideIcons.copy;
  /// Icons.folder_off_outlined
  static const IconData folderOff = LucideIcons.folderX;
  /// Icons.folder_open_rounded
  static const IconData folderOpen = LucideIcons.folderOpen;
  /// Icons.folder_special_outlined
  static const IconData folderCog = LucideIcons.folderCog;
  /// Lucide `tag-cog` (added after lucide_icons_flutter 4.0.5's Lucide 1.81;
  /// bundled as a single-glyph extra font).
  static const IconData tagCog = IconData(0xE8F4, fontFamily: 'LucideExtra');
  /// Icons.format_list_numbered_rounded
  static const IconData formatListNumbered = LucideIcons.listOrdered;
  /// Icons.group_add_outlined
  static const IconData groupAdd = LucideIcons.userPlus;
  /// Icons.help_outline_rounded
  static const IconData helpOutline = LucideIcons.circleHelp;
  /// Icons.hourglass_bottom_rounded
  static const IconData hourglassBottom = LucideIcons.hourglass;
  /// Icons.hourglass_empty_rounded
  static const IconData hourglassEmpty = LucideIcons.hourglass;
  /// Icons.hub_outlined
  static const IconData hub = LucideIcons.waypoints;
  /// Icons.indeterminate_check_box_rounded
  static const IconData indeterminateCheckBox = LucideIcons.squareMinus;
  /// Icons.info_outline_rounded
  static const IconData infoOutline = LucideIcons.info;
  /// Icons.insert_drive_file_outlined
  static const IconData insertDriveFile = LucideIcons.file;
  /// Icons.key_rounded
  static const IconData key = LucideIcons.keyRound;
  /// Icons.key_off_rounded
  static const IconData keyOff = LucideIcons.keyRound;
  /// Icons.label_outline_rounded
  static const IconData labelOutline = LucideIcons.tag;
  /// Icons.lan_outlined
  static const IconData lan = LucideIcons.network;
  /// Icons.language_rounded
  static const IconData language = LucideIcons.globe;
  /// Icons.laptop_mac_rounded
  static const IconData laptopMac = LucideIcons.laptop;
  /// Icons.layers_outlined
  static const IconData layers = LucideIcons.layers;
  /// Icons.link_rounded
  static const IconData link = LucideIcons.link;
  /// Icons.lock_open_rounded
  static const IconData lockOpen = LucideIcons.lockOpen;
  /// Icons.lock_outline_rounded
  static const IconData lockOutline = LucideIcons.lock;
  /// Icons.logout_rounded
  static const IconData logout = LucideIcons.logOut;
  /// Icons.manage_accounts_outlined
  static const IconData manageAccounts = LucideIcons.userCog;
  /// Icons.manage_search_rounded
  static const IconData manageSearch = LucideIcons.search;
  /// Icons.mark_email_read_outlined
  static const IconData markEmailRead = LucideIcons.mailCheck;
  /// Icons.more_horiz_rounded
  static const IconData moreHoriz = LucideIcons.ellipsis;
  /// Icons.north_rounded
  static const IconData north = LucideIcons.arrowUp;
  /// Icons.open_in_new_rounded
  static const IconData openInNew = LucideIcons.externalLink;
  /// Icons.pause_circle_outline_rounded
  static const IconData pauseCircleOutline = LucideIcons.circlePause;
  /// Icons.people_outline_rounded
  static const IconData peopleOutline = LucideIcons.users;
  /// Icons.person_outline_rounded
  static const IconData personOutline = LucideIcons.user;
  /// Icons.play_arrow_rounded
  static const IconData playArrow = LucideIcons.play;
  /// Icons.play_circle_outline_rounded
  static const IconData playCircleOutline = LucideIcons.circlePlay;
  /// Icons.power_settings_new_rounded
  static const IconData powerSettingsNew = LucideIcons.power;
  /// Icons.public_rounded
  static const IconData public = LucideIcons.globe;
  /// Icons.query_stats_rounded
  static const IconData queryStats = LucideIcons.chartLine;
  /// Icons.receipt_long_outlined
  static const IconData receiptLong = LucideIcons.receiptText;
  /// Icons.refresh_rounded
  static const IconData refresh = LucideIcons.refreshCw;
  /// Icons.remove_circle_outline_rounded
  static const IconData removeCircleOutline = LucideIcons.circleMinus;
  /// Icons.restart_alt_rounded
  static const IconData restartAlt = LucideIcons.rotateCcw;
  /// Icons.rocket_launch_outlined
  static const IconData rocketLaunch = LucideIcons.rocket;
  /// Icons.rss_feed_rounded
  static const IconData rssFeed = LucideIcons.rss;
  /// Icons.save_outlined
  static const IconData save = LucideIcons.save;
  /// Icons.save_alt_rounded
  static const IconData saveAlt = LucideIcons.download;
  /// Icons.schedule_rounded
  static const IconData schedule = LucideIcons.clock;
  /// Icons.search_rounded
  static const IconData search = LucideIcons.search;
  /// Icons.search_off_rounded
  static const IconData searchOff = LucideIcons.searchX;
  /// Icons.sell_outlined
  static const IconData sell = LucideIcons.tag;
  /// Icons.send_outlined
  static const IconData send = LucideIcons.send;
  /// Icons.settings_outlined
  static const IconData settings = LucideIcons.settings;
  /// Icons.settings_suggest_outlined
  static const IconData settingsSuggest = LucideIcons.settings2;
  /// Icons.shield_outlined
  static const IconData shield = LucideIcons.shield;
  /// Icons.south_rounded
  static const IconData south = LucideIcons.arrowDown;
  /// Icons.speed_rounded
  static const IconData speed = LucideIcons.gauge;
  /// Icons.stop_rounded
  static const IconData stop = LucideIcons.square;
  /// Icons.storage_rounded
  static const IconData storage = LucideIcons.database;
  /// Icons.subdirectory_arrow_right_rounded
  static const IconData subdirectoryArrowRight = LucideIcons.cornerDownRight;
  /// Icons.swap_vert_rounded
  static const IconData swapVert = LucideIcons.arrowUpDown;
  /// Icons.sync_rounded
  static const IconData sync = LucideIcons.refreshCw;
  /// Icons.system_update_alt_rounded
  static const IconData systemUpdateAlt = LucideIcons.download;
  /// Icons.table_rows_rounded
  static const IconData tableRows = LucideIcons.table;
  /// Icons.timelapse_rounded
  static const IconData timelapse = LucideIcons.timer;
  /// Icons.travel_explore_rounded
  static const IconData travelExplore = LucideIcons.globe;
  /// Icons.tune_rounded
  static const IconData tune = LucideIcons.slidersHorizontal;
  /// Icons.undo_rounded
  static const IconData undo = LucideIcons.undo2;
  /// Icons.vertical_align_bottom_rounded
  static const IconData verticalAlignBottom = LucideIcons.arrowDownToLine;
  /// Icons.vertical_align_top_rounded
  static const IconData verticalAlignTop = LucideIcons.arrowUpToLine;
  /// Icons.view_sidebar_outlined
  static const IconData viewSidebar = LucideIcons.panelLeft;
  /// Icons.visibility_outlined
  static const IconData visibility = LucideIcons.eye;
  /// Icons.visibility_off_outlined
  static const IconData visibilityOff = LucideIcons.eyeOff;
  /// Icons.warning_amber_rounded
  static const IconData warningAmber = LucideIcons.triangleAlert;
  /// Icons.wifi_tethering_rounded
  static const IconData wifiTethering = LucideIcons.wifi;
}
