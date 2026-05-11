import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:excel/excel.dart' hide Border;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

class SellerHomePage extends StatefulWidget {
  const SellerHomePage({super.key});

  @override
  State<SellerHomePage> createState() => _SellerHomePageState();
}

class _SellerHomePageState extends State<SellerHomePage> {
  final FirebaseFirestore firestore = FirebaseFirestore.instance;
  bool isUploading = false;

  // ─── Status flow (like Jahez / HungerStation) ────────────────────────────
  // جديد ──► مقبول ──► جاري التحضير ──► جاهز للتسليم ──► مكتمل
  //        └──► مرفوض

  static const Map<String, Color> statusColors = {
    'جديد': Color(0xFF26A69A),
    'مقبول': Color(0xFF1E88E5),
    'جاري التحضير': Color(0xFFFF8F00),
    'جاهز للتسليم': Color(0xFF7B1FA2),
    'مكتمل': Color(0xFF43A047),
    'مرفوض': Color(0xFFE53935),
  };

  Color _statusColor(String status) =>
      statusColors[status] ?? const Color(0xFF26A69A);

  // ─── Upload helpers ───────────────────────────────────────────────────────

  Future<void> pickAndUploadJson() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json'],
      withData: true,
    );
    if (result == null || result.files.single.bytes == null) return;
    setState(() => isUploading = true);
    try {
      final content = utf8.decode(result.files.single.bytes!);
      final decoded = jsonDecode(content);
      List products = [];
      if (decoded is List) {
        products = decoded;
      } else if (decoded is Map && decoded['products'] is List) {
        products = decoded['products'];
      } else {
        throw Exception('صيغة ملف JSON غير صحيحة');
      }
      final batch = firestore.batch();
      for (final item in products) {
        batch.set(firestore.collection('products').doc(), _convertJsonProduct(item));
      }
      await batch.commit();
      _showMessage('تم رفع ملف JSON بنجاح ✅');
    } catch (e) {
      _showMessage('خطأ في رفع JSON: $e');
    }
    setState(() => isUploading = false);
  }

  Future<void> pickAndUploadExcel() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['xlsx'],
      withData: true,
    );
    if (result == null || result.files.single.bytes == null) return;
    setState(() => isUploading = true);
    try {
      final excel = Excel.decodeBytes(result.files.single.bytes!);
      final sheet = excel.tables[excel.tables.keys.first];
      if (sheet == null || sheet.rows.length < 2) {
        throw Exception('ملف Excel فارغ أو غير صحيح');
      }
      final headers = sheet.rows.first
          .map((cell) => cell?.value.toString().trim().toLowerCase() ?? '')
          .toList();
      final batch = firestore.batch();
      for (int i = 1; i < sheet.rows.length; i++) {
        final row = sheet.rows[i];
        String getValue(String key) {
          final index = headers.indexOf(key.toLowerCase());
          if (index == -1 || index >= row.length) return '';
          return row[index]?.value.toString().trim() ?? '';
        }
        final name = getValue('name');
        if (name.isEmpty) continue;
        batch.set(firestore.collection('products').doc(), {
          'name': name,
          'price': double.tryParse(getValue('price')) ?? 0,
          'category': getValue('category'),
          'description': getValue('description'),
          'stock': int.tryParse(getValue('stock')) ?? 0,
          'imageUrl': getValue('imageurl'),
          'createdAt': FieldValue.serverTimestamp(),
        });
      }
      await batch.commit();
      _showMessage('تم رفع ملف Excel بنجاح ✅');
    } catch (e) {
      _showMessage('خطأ في رفع Excel: $e');
    }
    setState(() => isUploading = false);
  }

  Map<String, dynamic> _convertJsonProduct(dynamic item) => {
        'name': item['title'] ?? item['name'] ?? 'بدون اسم',
        'price': _toDouble(item['price']),
        'category': item['category'] ?? '',
        'description': item['description'] ?? '',
        'stock': _toInt(item['stock']),
        'imageUrl': item['thumbnail'] ?? item['image'] ?? '',
        'createdAt': FieldValue.serverTimestamp(),
      };

  double _toDouble(dynamic v) {
    if (v == null) return 0;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString()) ?? 0;
  }

  int _toInt(dynamic v) {
    if (v == null) return 0;
    if (v is num) return v.toInt();
    return int.tryParse(v.toString()) ?? 0;
  }

  // ─── Order status update ──────────────────────────────────────────────────

  Future<void> updateOrderStatus(String orderId, String status) async {
    await firestore.collection('orders').doc(orderId).update({
      'status': status,
      'updatedAt': FieldValue.serverTimestamp(),
    });
    _showMessage(_statusMessage(status));
  }

  String _statusMessage(String s) {
    switch (s) {
      case 'مقبول':
        return '✅ تم قبول الطلب';
      case 'جاري التحضير':
        return '👨‍🍳 بدأ تحضير الطلب';
      case 'جاهز للتسليم':
        return '📦 الطلب جاهز للتسليم';
      case 'مكتمل':
        return '🎉 تم تسليم الطلب بنجاح';
      case 'مرفوض':
        return '❌ تم رفض الطلب';
      default:
        return 'تم تحديث حالة الطلب';
    }
  }

  Future<void> _confirmReject(String orderId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('تأكيد الرفض', textAlign: TextAlign.center),
        content: const Text('هل أنت متأكد من رفض هذا الطلب؟',
            textAlign: TextAlign.center),
        actionsAlignment: MainAxisAlignment.center,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('رفض الطلب', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (confirmed == true) updateOrderStatus(orderId, 'مرفوض');
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message, textAlign: TextAlign.center),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        backgroundColor: const Color(0xFF26A69A),
      ),
    );
  }

  String formatDate(Timestamp? timestamp) {
    if (timestamp == null) return '';
    return DateFormat('yyyy/MM/dd - hh:mm a').format(timestamp.toDate());
  }

  // ─── Smart action buttons based on current status ─────────────────────────

  Widget _buildActionButtons(String orderId, String status) {
    // Terminal statuses – no actions
    if (status == 'مكتمل' || status == 'مرفوض') {
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 14),
        decoration: BoxDecoration(
          color: _statusColor(status).withOpacity(0.1),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          status == 'مكتمل' ? '🎉 تم إتمام الطلب' : '❌ تم رفض الطلب',
          style: TextStyle(
              color: _statusColor(status), fontWeight: FontWeight.bold),
          textAlign: TextAlign.center,
        ),
      );
    }

    if (status == 'جديد') {
      return Row(children: [
        Expanded(
          child: _actionBtn(
            label: 'قبول الطلب',
            icon: Icons.check_circle_outline,
            color: const Color(0xFF26A69A),
            onTap: () => updateOrderStatus(orderId, 'مقبول'),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _actionBtn(
            label: 'رفض الطلب',
            icon: Icons.cancel_outlined,
            color: const Color(0xFFE53935),
            onTap: () => _confirmReject(orderId),
          ),
        ),
      ]);
    }

    if (status == 'مقبول') {
      return Row(children: [
        Expanded(
          child: _actionBtn(
            label: 'بدء التحضير',
            icon: Icons.restaurant_menu,
            color: const Color(0xFFFF8F00),
            onTap: () => updateOrderStatus(orderId, 'جاري التحضير'),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _actionBtn(
            label: 'رفض الطلب',
            icon: Icons.cancel_outlined,
            color: const Color(0xFFE53935),
            onTap: () => _confirmReject(orderId),
          ),
        ),
      ]);
    }

    if (status == 'جاري التحضير') {
      return _actionBtn(
        label: 'الطلب جاهز للتسليم',
        icon: Icons.inventory_2_outlined,
        color: const Color(0xFF7B1FA2),
        onTap: () => updateOrderStatus(orderId, 'جاهز للتسليم'),
        fullWidth: true,
      );
    }

    if (status == 'جاهز للتسليم') {
      return _actionBtn(
        label: 'تأكيد الاستلام',
        icon: Icons.done_all,
        color: const Color(0xFF43A047),
        onTap: () => updateOrderStatus(orderId, 'مكتمل'),
        fullWidth: true,
      );
    }

    return const SizedBox.shrink();
  }

  Widget _actionBtn({
    required String label,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
    bool fullWidth = false,
  }) {
    final btn = ElevatedButton.icon(
      onPressed: onTap,
      icon: Icon(icon, size: 18),
      label: Text(label, style: const TextStyle(fontSize: 13)),
      style: ElevatedButton.styleFrom(
        backgroundColor: color,
        foregroundColor: Colors.white,
        elevation: 0,
        padding: const EdgeInsets.symmetric(vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
    return fullWidth ? SizedBox(width: double.infinity, child: btn) : btn;
  }

  // ─── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4F6F8),
      appBar: AppBar(
        backgroundColor: const Color(0xFF26A69A),
        foregroundColor: Colors.white,
        title: const Text(
          'تطبيق البائع',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 20),
        ),
        centerTitle: true,
        elevation: 0,
        leading: const Icon(Icons.menu),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // ── Upload card ──────────────────────────────────────────────────
          _uploadCard(),
          const SizedBox(height: 20),

          // ── Orders title ─────────────────────────────────────────────────
          const Text(
            'طلبات العملاء',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
            textAlign: TextAlign.right,
          ),
          const SizedBox(height: 12),

          // ── Orders list ──────────────────────────────────────────────────
          StreamBuilder<QuerySnapshot>(
            stream: firestore
                .collection('orders')
                .orderBy('createdAt', descending: true)
                .snapshots(),
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return const Center(child: Text('حدث خطأ في تحميل الطلبات'));
              }
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(
                    child: CircularProgressIndicator(
                        color: Color(0xFF26A69A)));
              }
              final orders = snapshot.data!.docs;
              if (orders.isEmpty) {
                return Card(
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                  child: const Padding(
                    padding: EdgeInsets.all(30),
                    child: Column(
                      children: [
                        Icon(Icons.inbox_outlined,
                            size: 48, color: Colors.grey),
                        SizedBox(height: 8),
                        Text('لا توجد طلبات حالياً',
                            style: TextStyle(color: Colors.grey)),
                      ],
                    ),
                  ),
                );
              }
              return Column(
                children: orders.map((doc) {
                  final data = doc.data() as Map<String, dynamic>;
                  final status = (data['status'] ?? 'جديد') as String;
                  final items = data['items'] as List? ?? [];
                  return _orderCard(doc.id, data, status, items);
                }).toList(),
              );
            },
          ),
        ],
      ),
    );
  }

  // ─── Upload card widget ────────────────────────────────────────────────────

  Widget _uploadCard() {
    return Card(
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            const Text(
              'رفع المنتجات إلى Firebase',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 16),
            if (isUploading)
              const CircularProgressIndicator(color: Color(0xFF26A69A))
            else
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: pickAndUploadExcel,
                      icon: const Icon(Icons.table_chart,
                          color: Color(0xFF217346)),
                      label: const Text('رفع ملف Excel',
                          style: TextStyle(color: Color(0xFF217346))),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: Color(0xFF217346)),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: pickAndUploadJson,
                      icon: const Icon(Icons.data_object,
                          color: Color(0xFF1565C0)),
                      label: const Text('رفع ملف JSON',
                          style: TextStyle(color: Color(0xFF1565C0))),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: Color(0xFF1565C0)),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  // ─── Order card widget ─────────────────────────────────────────────────────

  Widget _orderCard(String id, Map<String, dynamic> data, String status,
      List items) {
    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      elevation: 2,
      shape:
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── Header row: name + status badge ────────────────────────────
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    'العميل: ${data['customerName'] ?? 'غير معروف'}',
                    style: const TextStyle(
                        fontSize: 17, fontWeight: FontWeight.bold),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: _statusColor(status).withOpacity(0.15),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                        color: _statusColor(status).withOpacity(0.4)),
                  ),
                  child: Text(
                    status,
                    style: TextStyle(
                      color: _statusColor(status),
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),

            const SizedBox(height: 8),

            // ── Customer details ────────────────────────────────────────────
            _infoRow(Icons.phone_outlined, data['phone'] ?? ''),
            _infoRow(Icons.location_on_outlined, data['address'] ?? ''),
            _infoRow(Icons.access_time_outlined,
                formatDate(data['createdAt'])),

            const Divider(height: 20),

            // ── Products ────────────────────────────────────────────────────
            const Text('المنتجات:',
                style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            ...items.map((item) => Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text(
                    '• ${item['name']}  |  الكمية: ${item['quantity']}  |  السعر: ${item['price']} ريال',
                    style: const TextStyle(fontSize: 13),
                  ),
                )),

            const Divider(height: 20),

            // ── Total ───────────────────────────────────────────────────────
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'الإجمالي: ${data['total'] ?? 0} ريال',
                  style: const TextStyle(
                      fontWeight: FontWeight.bold, fontSize: 16),
                ),
              ],
            ),

            const SizedBox(height: 12),

            // ── Smart action buttons ────────────────────────────────────────
            _buildActionButtons(id, status),
          ],
        ),
      ),
    );
  }

  Widget _infoRow(IconData icon, String text) {
    if (text.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: [
          Icon(icon, size: 16, color: Colors.grey[600]),
          const SizedBox(width: 6),
          Expanded(
              child: Text(text, style: const TextStyle(fontSize: 13))),
        ],
      ),
    );
  }
}