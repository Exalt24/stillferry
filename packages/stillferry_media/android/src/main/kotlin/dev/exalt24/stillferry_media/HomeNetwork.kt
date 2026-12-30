package dev.exalt24.stillferry_media

import android.content.Context
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.RouteInfo
import android.os.Build
import java.net.Inet4Address
import java.net.InetAddress
import java.net.URI

/**
 * Whether the API key may leave the phone for this server now. HTTPS proves who is at the other end. HTTP
 * hands the key to whatever answers on that address, so it goes only to the phone itself, into a VPN that
 * routes the address, or over a network the person has called theirs.
 *
 * A network is told apart by what it gives the phone: the subnet, the router, the name servers and the
 * domain. Its name would need the location permission. Two networks set up exactly alike look the same.
 */
object HomeNetwork {
    fun mayCarryKey(context: Context, url: String, trusted: Collection<String>): Boolean {
        val uri = runCatching { URI(url) }.getOrNull() ?: return false
        if (!"http".equals(uri.scheme, ignoreCase = true)) return true
        val cm = context.getSystemService(ConnectivityManager::class.java)
        // With no network nothing can leave, and the call says so itself.
        val active = cm.activeNetwork ?: return true
        val addresses = addressesOf(uri.host)
        if (addresses.isNotEmpty() && addresses.all { it.isLoopbackAddress }) return true
        if (throughVpn(cm, active, addresses)) return true
        return physical(cm, active).any { fingerprint(cm, it) in trusted }
    }

    /** What the network in use is called. Null when a VPN carries the server's address: that needs no name. */
    fun id(context: Context, url: String): String? {
        val cm = context.getSystemService(ConnectivityManager::class.java)
        val active = cm.activeNetwork ?: return null
        val host = runCatching { URI(url).host }.getOrNull()
        if (throughVpn(cm, active, addressesOf(host))) return null
        return physical(cm, active).firstNotNullOfOrNull { fingerprint(cm, it) }
    }

    private fun addressesOf(host: String?): List<InetAddress> =
        if (host.isNullOrEmpty()) emptyList()
        else runCatching { InetAddress.getAllByName(host).toList() }.getOrDefault(emptyList())

    private fun isVpn(cm: ConnectivityManager, network: Network) =
        cm.getNetworkCapabilities(network)?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true

    private fun throughVpn(cm: ConnectivityManager, active: Network, addresses: List<InetAddress>): Boolean {
        if (!isVpn(cm, active)) return false
        val routes = cm.getLinkProperties(active)?.routes ?: return false
        if (addresses.isEmpty()) return routes.any { it.isDefaultRoute && carries(it) }
        return addresses.all { address ->
            val best = routes.filter { it.matches(address) }.maxByOrNull { it.destination.prefixLength }
            best != null && carries(best)
        }
    }

    /** Android 13 lists what a VPN leaves out as routes too. */
    private fun carries(route: RouteInfo) = Build.VERSION.SDK_INT < 33 || route.type == RouteInfo.RTN_UNICAST

    @Suppress("DEPRECATION")
    private fun physical(cm: ConnectivityManager, active: Network): List<Network> {
        if (!isVpn(cm, active)) return listOf(active)
        val others = cm.allNetworks.filter { network ->
            !isVpn(cm, network) &&
                cm.getNetworkCapabilities(network)?.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) == true
        }
        // What the VPN leaves out goes over Wi-Fi when there is one.
        val local = others.filter { network ->
            val caps = cm.getNetworkCapabilities(network)
            caps != null && (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) || caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET))
        }
        return local.ifEmpty { others }
    }

    private fun fingerprint(cm: ConnectivityManager, network: Network): String? {
        val link: LinkProperties = cm.getLinkProperties(network) ?: return null
        // Mobile data that happens to hand out the same addresses is still not the home network.
        val mobile = cm.getNetworkCapabilities(network)?.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) == true
        val subnets = link.linkAddresses
            .filter { it.address is Inet4Address }
            .map { "${prefix(it.address, it.prefixLength)}/${it.prefixLength}" }
        val gateways = link.routes
            .filter { it.isDefaultRoute }
            .mapNotNull { it.gateway }
            .filter { !it.isAnyLocalAddress }
        // An IPv6 router can be announced seconds after the rest, so it names a network only where
        // there is no IPv4 one.
        val routers = gateways.filterIsInstance<Inet4Address>().ifEmpty { gateways }
            .mapNotNull { it.hostAddress?.substringBefore('%') }
        if (subnets.isEmpty() && routers.isEmpty()) return null
        val names = link.dnsServers.filterIsInstance<Inet4Address>().mapNotNull { it.hostAddress }
        return listOf(listOf(if (mobile) "mobile" else "local"), subnets, routers, names, listOfNotNull(link.domains))
            .joinToString("|") { part -> part.distinct().sorted().joinToString(",") }
    }

    private fun prefix(address: InetAddress, prefix: Int): String {
        val bytes = address.address
        for (i in bytes.indices) {
            val keep = (prefix - i * 8).coerceIn(0, 8)
            bytes[i] = (bytes[i].toInt() and (0xff shl (8 - keep))).toByte()
        }
        return InetAddress.getByAddress(bytes).hostAddress ?: ""
    }
}
