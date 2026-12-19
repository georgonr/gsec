/*
 * GSEC (LORA-PHASE2): the "LoRa" tab — its own world with "Conversations | Contacts | Groups | Network", the device behind
 * the chip and "+" (spec §12). One back stack owned by the tab (survives switching home tabs), like the iPhone
 * GSecCoreTabView. Device search uses the system companion picker on Android ≥ 13 (§11.2), else the in-app scan.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.lora.impl.ui

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.IntentSenderRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalClipboard
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.toClipEntry
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import com.google.accompanist.permissions.ExperimentalPermissionsApi
import com.google.accompanist.permissions.isGranted
import com.google.accompanist.permissions.rememberMultiplePermissionsState
import com.google.accompanist.permissions.rememberPermissionState
import io.element.android.compound.theme.ElementTheme
import io.element.android.features.gsecextras.api.GsecExtraOpenRequests
import io.element.android.features.lora.impl.R
import io.element.android.features.lora.impl.service.LoRaCompanion
import io.element.android.libraries.designsystem.components.dialogs.ConfirmationDialog
import io.element.android.libraries.designsystem.components.dialogs.ErrorDialog
import io.element.android.libraries.designsystem.components.dialogs.TextFieldDialog
import io.element.android.libraries.designsystem.theme.components.Text
import io.element.android.libraries.gseccore.ConversationId
import io.element.android.libraries.gseccore.Hex
import io.element.android.libraries.qrcode.QrCodeCameraView
import kotlinx.coroutines.launch

sealed interface LoRaScreen {
    data object Scan : LoRaScreen
    data object Device : LoRaScreen
    data object DeviceDetails : LoRaScreen
    data class Conversation(val id: String) : LoRaScreen
    data class Profile(val key: String) : LoRaScreen
    data object Add : LoRaScreen
    data object ManualAdd : LoRaScreen
    data object OutOfRange : LoRaScreen
    data object NetworkOlder : LoRaScreen
    data class Qr(val title: String, val link: String) : LoRaScreen
    data object GsecPicker : LoRaScreen
    data object NewConversation : LoRaScreen
    data object ScanQr : LoRaScreen
}

private sealed interface LoRaDialog {
    data object CreatePrivate : LoRaDialog
    data class RenameContact(val key: String, val current: String) : LoRaDialog
    data class RenameNode(val current: String) : LoRaDialog
    data class RemoveContact(val key: String, val name: String) : LoRaDialog
    data class GroupMenu(val secret: String, val name: String) : LoRaDialog
    data class RemoveGroup(val secret: String, val name: String) : LoRaDialog
}

/** The tab's back stack and segment; kept by the owner (session scope) so they survive switching home tabs. */
@Stable
class LoRaTabNavigation {
    var stack: List<LoRaScreen> by mutableStateOf(emptyList())
        private set
    var segment: LoRaSegment by mutableStateOf(LoRaSegment.Conversations)

    val current: LoRaScreen? get() = stack.lastOrNull()

    fun push(screen: LoRaScreen) {
        stack = stack + screen
    }

    fun pop() {
        if (stack.isNotEmpty()) stack = stack.dropLast(1)
    }

    fun replace(screens: List<LoRaScreen>) {
        stack = screens
    }
}

/**
 * @param onExit back from the root; null in the home tab (the tab bar is the way out)
 */
@OptIn(ExperimentalPermissionsApi::class)
@SuppressLint("MissingPermission")
@Composable
fun LoRaTab(
    state: LoRaState,
    navigation: LoRaTabNavigation,
    companion: LoRaCompanion?,
    contentPadding: PaddingValues,
    onExit: (() -> Unit)?,
    modifier: Modifier = Modifier,
) {
    val sink = state.eventSink
    val context = LocalContext.current
    val clipboard = LocalClipboard.current
    val scope = rememberCoroutineScope()
    var dialog by remember { mutableStateOf<LoRaDialog?>(null) }
    var manualKey by remember { mutableStateOf("") }
    var manualName by remember { mutableStateOf("") }
    var manualError by remember { mutableStateOf<String?>(null) }
    val invalidKey = stringResource(R.string.gsec_lora_invalid_public_key)

    BackHandler(enabled = navigation.stack.isNotEmpty()) { navigation.pop() }

    fun openConversation(id: String) {
        navigation.push(LoRaScreen.Conversation(id))
    }

    fun openContactConversation(key: String) {
        sink(LoRaEvent.OpenContact(key))
        openConversation(ConversationId.contact(key))
    }

    // A tapped notification opens the conversation (spec §11.2).
    val openRequest by GsecExtraOpenRequests.pending.collectAsState()
    LaunchedEffect(openRequest) {
        val request = openRequest ?: return@LaunchedEffect
        val id = request.conversationId ?: return@LaunchedEffect
        navigation.segment = if (ConversationId.groupSecret(id) != null) LoRaSegment.Groups else LoRaSegment.Conversations
        navigation.replace(listOf(LoRaScreen.Conversation(id)))
        GsecExtraOpenRequests.consumed(request)
    }

    // An asynchronous add finished: back to the list where the new item is.
    LaunchedEffect(state.after) {
        val after = state.after ?: return@LaunchedEffect
        navigation.segment = when (after) {
            LoRaAfter.Contacts -> LoRaSegment.Contacts
            LoRaAfter.Groups -> LoRaSegment.Groups
            LoRaAfter.Network -> LoRaSegment.Network
        }
        navigation.replace(emptyList())
        sink(LoRaEvent.ConsumeAfter)
    }

    // Device search: Bluetooth permissions (+ notifications for the ongoing connection), then the companion picker.
    val notificationPermission = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) listOf(Manifest.permission.POST_NOTIFICATIONS) else emptyList()
    val intentSenderLauncher = rememberLauncherForActivityResult(ActivityResultContracts.StartIntentSenderForResult()) {}
    val enableBluetooth = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { sink(LoRaEvent.Reconnect) }
    fun startSearch() {
        if (state.canUseCompanion && companion != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val main = Handler(Looper.getMainLooper())
            companion.associate(
                onPending = { sender -> main.post { runCatching { intentSenderLauncher.launch(IntentSenderRequest.Builder(sender).build()) } } },
                onCreated = { address, name ->
                    main.post {
                        sink(LoRaEvent.Connect(address, name))
                        navigation.replace(listOf(LoRaScreen.Device))
                    }
                },
                onFailure = { },
            )
        } else {
            navigation.push(LoRaScreen.Scan)
        }
    }
    val searchPermissions = rememberMultiplePermissionsState(loraScanPermissions() + notificationPermission) { result ->
        if (loraScanPermissions().all { result[it] == true }) startSearch()
    }
    fun search() {
        if (loraScanPermissions().all { p -> searchPermissions.permissions.firstOrNull { it.permission == p }?.status?.isGranted == true }) {
            if (notificationPermission.isNotEmpty() && searchPermissions.permissions.any { it.permission == notificationPermission[0] && !it.status.isGranted }) {
                searchPermissions.launchMultiplePermissionRequest()
            } else {
                startSearch()
            }
        } else {
            searchPermissions.launchMultiplePermissionRequest()
        }
    }
    val connectPermissions = rememberMultiplePermissionsState(loraScanPermissions()) { result ->
        if (result.values.all { it }) sink(LoRaEvent.Reconnect)
    }

    when (val screen = navigation.current) {
        null -> LoRaHomeView(
            state = state.home,
            chipText = state.home.chip?.let(state.texts::chipText),
            segment = navigation.segment,
            onSegmentChange = { navigation.segment = it },
            contentPadding = contentPadding,
            onChip = { navigation.push(LoRaScreen.Device) },
            onConnect = ::search,
            onOpenConversation = ::openConversation,
            onOpenContact = ::openContactConversation,
            onOutOfRange = { navigation.push(LoRaScreen.OutOfRange) },
            onNetworkOlder = { navigation.push(LoRaScreen.NetworkOlder) },
            onNewConversation = { navigation.push(LoRaScreen.NewConversation) },
            onAdd = { navigation.push(LoRaScreen.Add) },
            onGroupAction = { action ->
                when (action) {
                    LoRaGroupAction.CreatePrivate -> dialog = LoRaDialog.CreatePrivate
                    LoRaGroupAction.AddFromQr -> navigation.push(LoRaScreen.ScanQr)
                }
            },
            onBackClick = onExit,
            modifier = modifier,
        )
        LoRaScreen.Scan -> {
            DisposableEffect(Unit) {
                sink(LoRaEvent.StartScan)
                onDispose { sink(LoRaEvent.StopScan) }
            }
            LoRaScanView(
                devices = state.foundDevices,
                problem = state.device.notice,
                onBackClick = navigation::pop,
                onSelect = { device ->
                    sink(LoRaEvent.Connect(device.address, device.name))
                    navigation.replace(listOf(LoRaScreen.Device))
                },
                modifier = modifier,
            )
        }
        LoRaScreen.Device -> LoRaDeviceView(
            state = state.device,
            statusText = state.texts.deviceStatusText(state.device.phase),
            onBackClick = navigation::pop,
            onDetails = { navigation.push(LoRaScreen.DeviceDetails) },
            onRename = { dialog = LoRaDialog.RenameNode(state.device.myName.orEmpty()) },
            onChooseOther = ::search,
            onConnect = {
                when {
                    state.device.phase == LoRaDevicePhase.BluetoothOff ->
                        runCatching { enableBluetooth.launch(Intent(BluetoothAdapter.ACTION_REQUEST_ENABLE)) }
                    !connectPermissions.allPermissionsGranted -> connectPermissions.launchMultiplePermissionRequest()
                    else -> sink(LoRaEvent.Reconnect)
                }
            },
            onDisconnect = { sink(LoRaEvent.Disconnect) },
            onForget = {
                sink(LoRaEvent.Forget)
                navigation.replace(emptyList())
            },
            modifier = modifier,
        )
        LoRaScreen.DeviceDetails -> LoRaDeviceDetailsView(state.device, onBackClick = navigation::pop, modifier = modifier)
        is LoRaScreen.Conversation -> {
            DisposableEffect(screen.id) {
                sink(LoRaEvent.OpenConversation(screen.id))
                onDispose { sink(LoRaEvent.CloseConversation(screen.id)) }
            }
            val conversation = state.conversation?.takeIf { it.id == screen.id }
            if (conversation != null) {
                val resources = context.resources
                LoRaConversationView(
                    state = conversation,
                    counterText = { remaining ->
                        if (remaining < 0) {
                            resources.getQuantityString(R.plurals.gsec_lora_shorten_by, -remaining, -remaining)
                        } else {
                            resources.getQuantityString(R.plurals.gsec_lora_chars_left, remaining, remaining)
                        }
                    },
                    onBackClick = navigation::pop,
                    onSend = { sink(LoRaEvent.Send(screen.id, it)) },
                    onRetry = { sink(LoRaEvent.Retry(it)) },
                    onDelete = { sink(LoRaEvent.DeleteMessage(it)) },
                    onInfo = {
                        val key = conversation.contactKey
                        val secret = ConversationId.groupSecret(screen.id)
                        when {
                            key != null -> navigation.push(LoRaScreen.Profile(key))
                            secret != null -> dialog = LoRaDialog.GroupMenu(secret, conversation.title)
                        }
                    },
                    modifier = modifier,
                )
            } else {
                Box(modifier.fillMaxSize())
            }
        }
        is LoRaScreen.Profile -> {
            DisposableEffect(screen.key) { onDispose { sink(LoRaEvent.ClearRouteMessage) } }
            val profile = state.profile(screen.key)
            if (profile == null) {
                LaunchedEffect(Unit) { navigation.pop() }
            } else {
                LoRaProfileView(
                    state = profile,
                    routeMessage = state.routeMessage,
                    isFindingRoute = state.isFindingRoute,
                    onBackClick = navigation::pop,
                    onWriteLoRa = { openContactConversation(screen.key) },
                    onWriteInternet = { state.gsecRoomOf(screen.key)?.let { sink(LoRaEvent.OpenRoom(it)) } },
                    onShareQr = { state.contactLink(screen.key)?.let { navigation.push(LoRaScreen.Qr(profile.title, it)) } },
                    onRename = { dialog = LoRaDialog.RenameContact(screen.key, state.contactAlias(screen.key) ?: profile.title) },
                    onFindRoute = { sink(LoRaEvent.FindRoute(screen.key)) },
                    onRemove = { dialog = LoRaDialog.RemoveContact(screen.key, profile.title) },
                    modifier = modifier,
                )
            }
        }
        LoRaScreen.Add -> {
            val myContact = stringResource(R.string.gsec_lora_add_my_contact)
            LoRaAddView(
                state = state.add,
                onBackClick = navigation::pop,
                onScanQr = { navigation.push(LoRaScreen.ScanQr) },
                onFromGsec = {
                    sink(LoRaEvent.LoadGsecRooms)
                    navigation.push(LoRaScreen.GsecPicker)
                },
                onManual = {
                    manualError = null
                    navigation.push(LoRaScreen.ManualAdd)
                },
                onAddHeard = { sink(LoRaEvent.AddHeard(it)) },
                onShareMine = { state.add.ownContactLink?.let { navigation.push(LoRaScreen.Qr(myContact, it)) } },
                onAnnounce = { sink(LoRaEvent.Announce) },
                modifier = modifier,
            )
        }
        LoRaScreen.ManualAdd -> LoRaManualAddView(
            publicKey = manualKey,
            name = manualName,
            error = manualError,
            onPublicKeyChange = {
                manualKey = it
                manualError = null
            },
            onNameChange = { manualName = it },
            onBackClick = navigation::pop,
            onAdd = {
                val key = manualKey.trim().lowercase()
                if (key.length != 64 || !Hex.isLowerHex(key, 64)) {
                    manualError = invalidKey
                } else {
                    sink(LoRaEvent.AddContact(key, manualName))
                    manualKey = ""
                    manualName = ""
                    navigation.segment = LoRaSegment.Contacts
                    navigation.replace(emptyList())
                }
            },
            modifier = modifier,
        )
        LoRaScreen.OutOfRange -> LoRaOutOfRangeView(
            state = state.outOfRange,
            onBackClick = navigation::pop,
            onOpen = ::openContactConversation,
            onCleanup = { sink(LoRaEvent.Cleanup) },
            modifier = modifier,
        )
        LoRaScreen.NetworkOlder -> LoRaNetworkListView(state.olderNetwork, onBackClick = navigation::pop, modifier = modifier)
        is LoRaScreen.Qr -> LoRaQrView(screen.title, screen.link, onBackClick = navigation::pop, modifier = modifier)
        LoRaScreen.GsecPicker -> LoRaGsecPickerView(
            rooms = state.gsecRooms,
            onBackClick = navigation::pop,
            onPick = { sink(LoRaEvent.PickGsecRoom(it)) },
            modifier = modifier,
        )
        LoRaScreen.NewConversation -> LoRaContactPickerView(
            rows = state.savedPeople,
            onBackClick = navigation::pop,
            onPick = { key ->
                navigation.pop()
                openContactConversation(key)
            },
            modifier = modifier,
        )
        LoRaScreen.ScanQr -> LoRaQrScanScreen(
            onBackClick = navigation::pop,
            onCode = { code ->
                navigation.pop()
                sink(LoRaEvent.Scanned(code))
            },
            modifier = modifier,
        )
    }

    when (val d = dialog) {
        null -> Unit
        LoRaDialog.CreatePrivate -> TextFieldDialog(
            title = stringResource(R.string.gsec_lora_group_create_private),
            onSubmit = {
                dialog = null
                sink(LoRaEvent.CreatePrivateGroup(it))
            },
            onDismissRequest = { dialog = null },
            value = "",
            placeholder = stringResource(R.string.gsec_lora_group_name),
            validation = { !it.isNullOrBlank() },
            submitText = stringResource(R.string.gsec_lora_add),
        )
        is LoRaDialog.RenameContact -> TextFieldDialog(
            title = stringResource(R.string.gsec_lora_profile_rename),
            onSubmit = {
                dialog = null
                sink(LoRaEvent.RenameContact(d.key, it))
            },
            onDismissRequest = { dialog = null },
            value = d.current,
            placeholder = stringResource(R.string.gsec_lora_name),
            submitText = stringResource(R.string.gsec_lora_save),
        )
        is LoRaDialog.RenameNode -> TextFieldDialog(
            title = stringResource(R.string.gsec_lora_device_my_name),
            onSubmit = {
                dialog = null
                sink(LoRaEvent.SetNodeName(it))
            },
            onDismissRequest = { dialog = null },
            value = d.current,
            placeholder = stringResource(R.string.gsec_lora_name),
            validation = { !it.isNullOrBlank() },
            submitText = stringResource(R.string.gsec_lora_save),
        )
        is LoRaDialog.RemoveContact -> ConfirmationDialog(
            title = stringResource(R.string.gsec_lora_profile_remove),
            content = stringResource(R.string.gsec_lora_profile_remove_confirm, d.name),
            submitText = stringResource(R.string.gsec_lora_remove),
            cancelText = stringResource(R.string.gsec_lora_cancel),
            destructiveSubmit = true,
            onSubmitClick = {
                dialog = null
                sink(LoRaEvent.RemoveContact(d.key))
                navigation.replace(emptyList())
            },
            onDismiss = { dialog = null },
        )
        is LoRaDialog.GroupMenu -> {
            val link = state.groupLink(d.secret)
            LoRaMenuDialog(
                title = d.name,
                items = buildList {
                    if (link != null) {
                        add(stringResource(R.string.gsec_lora_group_share) to { navigation.push(LoRaScreen.Qr(d.name, link)) })
                        val copy: () -> Unit = {
                            scope.launch { clipboard.setClipEntry(android.content.ClipData.newPlainText("LoRa", link).toClipEntry()) }
                        }
                        add(stringResource(R.string.gsec_lora_group_copy_link) to copy)
                    }
                    add(stringResource(R.string.gsec_lora_group_remove) to { dialog = LoRaDialog.RemoveGroup(d.secret, d.name) })
                },
                destructiveLast = true,
                cancel = stringResource(R.string.gsec_lora_cancel),
                onDismiss = { dialog = null },
                onItem = { action ->
                    dialog = null
                    action()
                },
            )
        }
        is LoRaDialog.RemoveGroup -> ConfirmationDialog(
            title = stringResource(R.string.gsec_lora_group_remove),
            content = stringResource(R.string.gsec_lora_group_remove_confirm, d.name),
            submitText = stringResource(R.string.gsec_lora_remove),
            cancelText = stringResource(R.string.gsec_lora_cancel),
            destructiveSubmit = true,
            onSubmitClick = {
                dialog = null
                sink(LoRaEvent.RemoveGroup(d.secret))
                navigation.replace(emptyList())
            },
            onDismiss = { dialog = null },
        )
    }

    state.info?.let { info ->
        ErrorDialog(
            title = null,
            content = info,
            submitText = stringResource(R.string.gsec_lora_got_it),
            onSubmit = { sink(LoRaEvent.DismissInfo) },
        )
    }
}

/** An action list dialog (group menu). */
@Composable
private fun LoRaMenuDialog(
    title: String,
    items: List<Pair<String, () -> Unit>>,
    destructiveLast: Boolean,
    cancel: String,
    onDismiss: () -> Unit,
    onItem: (() -> Unit) -> Unit,
) {
    Dialog(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(16.dp))
                .background(ElementTheme.colors.bgCanvasDefault)
                .padding(vertical = 8.dp),
        ) {
            Text(
                title,
                modifier = Modifier.padding(horizontal = 20.dp, vertical = 12.dp),
                style = ElementTheme.typography.fontHeadingSmMedium,
                color = ElementTheme.colors.textPrimary,
            )
            items.forEachIndexed { index, (label, action) ->
                val destructive = destructiveLast && index == items.lastIndex
                Text(
                    label,
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable { onItem(action) }
                        .padding(horizontal = 20.dp, vertical = 14.dp),
                    style = ElementTheme.typography.fontBodyLgRegular,
                    color = if (destructive) LoRaColors.Red else LoRaColors.Accent,
                )
            }
            Text(
                cancel,
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable(onClick = onDismiss)
                    .padding(horizontal = 20.dp, vertical = 14.dp),
                style = ElementTheme.typography.fontBodyLgMedium,
                color = ElementTheme.colors.textSecondary,
            )
        }
    }
}

/** "Scan QR code" (libraries/qrcode camera); asks for the camera permission. */
@OptIn(ExperimentalPermissionsApi::class)
@Composable
private fun LoRaQrScanScreen(onBackClick: () -> Unit, onCode: (String) -> Unit, modifier: Modifier = Modifier) {
    val camera = rememberPermissionState(Manifest.permission.CAMERA)
    LaunchedEffect(Unit) { if (!camera.status.isGranted) camera.launchPermissionRequest() }
    var done by remember { mutableStateOf(false) }
    LoRaScreenScaffold(title = stringResource(R.string.gsec_lora_add_scan_qr), onBackClick = onBackClick, modifier = modifier) { padding ->
        Box(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .consumeWindowInsets(padding),
        ) {
            if (camera.status.isGranted) {
                QrCodeCameraView(
                    onScanQrCode = { bytes ->
                        if (!done) {
                            done = true
                            onCode(bytes.decodeToString())
                        }
                    },
                    isScanning = !done,
                    modifier = Modifier.fillMaxSize(),
                )
            } else {
                LoRaHint(stringResource(R.string.gsec_lora_qr_camera_unavailable))
            }
        }
    }
}
